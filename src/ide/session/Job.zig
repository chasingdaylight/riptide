//! A write of a session's file on a thread of its own (#772), so that a
//! large text or a slow disk does not stop the window. The thread reads
//! what it is given and touches `result`, `took_us` and `done` alone; the
//! rest is read after it is joined.

const std = @import("std");
const file = @import("file.zig");
const Store = @import("Store.zig");
const Wake = @import("../../project/Process.zig").Wake;

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Job = @This();

gpa: Allocator,
io: Io,
/// The parts, the root and the path.
arena: std.heap.ArenaAllocator,
root: []const u8,
path: []const u8,
parts: []const file.Part,
/// `Session.keyOf` of what is written.
key: u64,
wake: ?Wake,
result: Result = .failed,
took_us: u64 = 0,
done: std.atomic.Value(bool) = .init(false),
thread: std.Thread = undefined,

/// No error, which is another one in a program compiled apart.
pub const Result = enum { written, failed };

/// Starts writing `parts`, which are in `arena`, as `store`'s file; takes
/// `arena`, but not where it fails.
pub fn start(gpa: Allocator, io: Io, arena: *std.heap.ArenaAllocator, store: *const Store, parts: []const file.Part, key: u64, wake: ?Wake) (Allocator.Error || std.Thread.SpawnError)!*Job {
    const a = arena.allocator();
    const root = try a.dupe(u8, store.root);
    const path = try a.dupe(u8, store.path);
    const self = try gpa.create(Job);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = io, .arena = arena.*, .root = root, .path = path, .parts = parts, .key = key, .wake = wake };
    self.thread = try std.Thread.spawn(.{}, run, .{self});
    return self;
}

fn run(self: *Job) void {
    const from = Io.Timestamp.now(self.io, .awake);
    if (write(self.gpa, self.io, self.path, self.root, self.parts)) {
        self.result = .written;
    } else |_| {}
    self.took_us = @intCast(@max(0, @divTrunc(from.untilNow(self.io, .awake).nanoseconds, std.time.ns_per_us)));
    const wake = self.wake;
    self.done.store(true, .release);
    if (wake) |w| w.func(w.ctx);
}

/// Writes the file `path` of `parts`.
pub fn write(gpa: Allocator, io: Io, path: []const u8, root: []const u8, parts: []const file.Part) (Allocator.Error || error{CannotWrite})!void {
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    file.write(&out.writer, root, parts) catch return error.OutOfMemory;
    try Store.write(gpa, io, path, out.written());
}

pub fn finished(self: *const Job) bool {
    return self.done.load(.acquire);
}

pub const Done = struct { key: u64, result: Result, took_us: u64 };

/// Waits for the write and frees the job.
pub fn finish(self: *Job) Done {
    self.thread.join();
    const done: Done = .{ .key = self.key, .result = self.result, .took_us = self.took_us };
    self.arena.deinit();
    self.gpa.destroy(self);
    return done;
}
