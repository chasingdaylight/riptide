//! Fetches the images of a crash dump's modules that are nowhere on the
//! machine from the symbol servers (#752), one at a time on a thread of its
//! own, when a read or an unwind first misses them: they go into the symbol
//! cache, under the settings PDBs are fetched by. The control thread then
//! gives each to its dump (`open.setImage`). Not the reference's.

const std = @import("std");
const types = @import("../types.zig");
const Ctrl = @import("../Ctrl.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Handle = types.Handle;
const ImageFetcher = @This();

ctrl: *Ctrl,
mutex: Io.Mutex = .init,
cv: Io.Condition = .init,
/// The modules asked for, the first next.
queue: std.ArrayList(Handle) = .empty,
/// Set at the end: a fetch going on is given up.
quit: std.atomic.Value(bool) = .init(false),
thread: ?std.Thread = null,

/// Starts the thread, once; from the control thread, whose code stays as
/// long as the engine.
pub fn start(f: *ImageFetcher) std.Thread.SpawnError!void {
    if (f.thread == null) f.thread = try std.Thread.spawn(.{}, work, .{f});
}

/// Ends the thread; nothing is fetched after.
pub fn stop(f: *ImageFetcher) void {
    {
        f.mutex.lockUncancelable(f.ctrl.io);
        defer f.mutex.unlock(f.ctrl.io);
        f.quit.store(true, .release);
        f.cv.broadcast(f.ctrl.io);
    }
    if (f.thread) |t| t.join();
    f.thread = null;
}

pub fn deinit(f: *ImageFetcher) void {
    f.queue.deinit(f.ctrl.gpa);
}

/// Asks for the image of `module`; from any thread.
pub fn want(f: *ImageFetcher, module: Handle) void {
    f.mutex.lockUncancelable(f.ctrl.io);
    defer f.mutex.unlock(f.ctrl.io);
    if (f.quit.load(.acquire)) return;
    f.queue.append(f.ctrl.gpa, module) catch return;
    f.cv.signal(f.ctrl.io);
}

fn work(f: *ImageFetcher) void {
    var arena_state: std.heap.ArenaAllocator = .init(f.ctrl.gpa);
    defer arena_state.deinit();
    while (f.next()) |module| {
        _ = arena_state.reset(.retain_capacity);
        f.fetch(arena_state.allocator(), module) catch {};
    }
}

fn next(f: *ImageFetcher) ?Handle {
    f.mutex.lockUncancelable(f.ctrl.io);
    defer f.mutex.unlock(f.ctrl.io);
    while (true) {
        if (f.quit.load(.acquire)) return null;
        if (f.queue.items.len != 0) return f.queue.orderedRemove(0);
        f.cv.waitUncancelable(f.ctrl.io, &f.mutex);
    }
}

fn fetch(f: *ImageFetcher, arena: Allocator, module: Handle) Allocator.Error!void {
    const di = f.ctrl.di;
    const symbols = if (di.symbols) |*s| s else return;
    const id = try f.ctrl.machines.dumps.imageId(arena, module) orelse return;
    const places = try symbols.imagePlaces(arena, id.name, id.time_date_stamp, id.size);
    if (!places.download or !try symbols.wants(places.cache)) return;
    di.pushEvent(.download_started, places.cache);
    const got = try symbols.fetch(places.cache, &f.quit);
    di.pushEvent(if (got) .download_ended else .download_failed, places.cache);
    if (got) try f.ctrl.pushMsgs(&.{.{ .kind = .set_dump_image, .entity = module, .path = places.cache }});
}
