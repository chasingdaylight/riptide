//! What the folder of the sessions has (#896): each project's session and
//! what was kept aside of one that could not be read, with the texts not
//! saved in it, for the Sessions view (`ide/sessions_view.zig`) to show and
//! delete. RIPTIDE deletes none of them by itself.

const std = @import("std");
const file = @import("file.zig");
const Store = @import("Store.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Listing = @This();

pub const Entry = struct {
    /// The file's in the folder.
    name: []const u8,
    /// Kept of a session that could not be read whole.
    aside: bool = false,
    /// The project's folder, empty for the window without one; null where
    /// the file does not say.
    root: ?[]const u8 = null,
    /// Whether that folder is no longer there.
    gone: bool = false,
    written: Io.Timestamp = .zero,
    /// The files of the texts not saved.
    texts: []const []const u8 = &.{},
    /// Whether a part cannot be read, which may be such a text.
    damaged: bool = false,
    /// Of the bytes.
    hash: u64 = 0,

    /// Whether what goes with it may be nowhere else.
    pub fn precious(self: *const Entry) bool {
        return self.texts.len != 0 or self.damaged;
    }
};

arena: std.heap.ArenaAllocator,
/// The one written last first.
entries: []const Entry = &.{},
/// Whether the folder is to be read again.
stale: bool = true,
/// The one whose deletion is asked about, in an arena of its own.
asked: ?Entry = null,
asked_arena: std.heap.ArenaAllocator,

pub fn init(gpa: Allocator) Listing {
    return .{ .arena = .init(gpa), .asked_arena = .init(gpa) };
}

pub fn deinit(self: *Listing) void {
    self.arena.deinit();
    self.asked_arena.deinit();
}

/// Reads the folder again.
pub fn read(self: *Listing, io: Io, folder: []const u8) Allocator.Error!void {
    self.stale = false;
    self.entries = &.{};
    _ = self.arena.reset(.retain_capacity);
    const arena = self.arena.allocator();
    var dir = Io.Dir.cwd().openDir(io, folder, .{ .iterate = true }) catch return;
    defer dir.close(io);
    // a session may be large, and little of it is shown
    var scratch: std.heap.ArenaAllocator = .init(self.arena.child_allocator);
    defer scratch.deinit();
    var out: std.ArrayList(Entry) = .empty;
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (!isOne(e.name)) continue;
        _ = scratch.reset(.retain_capacity);
        const x = try entryOf(scratch.allocator(), io, folder, e.name) orelse continue;
        try out.append(arena, try dupe(arena, &x));
    }
    std.mem.sort(Entry, out.items, {}, newer);
    self.entries = out.items;
}

fn newer(_: void, a: Entry, b: Entry) bool {
    if (a.written.nanoseconds != b.written.nanoseconds) return a.written.nanoseconds > b.written.nanoseconds;
    return std.mem.lessThan(u8, a.name, b.name);
}

fn isOne(name: []const u8) bool {
    return std.mem.endsWith(u8, name, Store.ending) or std.mem.endsWith(u8, name, Store.unread_ending);
}

pub fn find(self: *const Listing, name: []const u8) ?*const Entry {
    for (self.entries) |*e| if (std.mem.eql(u8, e.name, name)) return e;
    return null;
}

/// The file `name` as it is now, in `arena`; null for none, or one that
/// cannot be read at all.
pub fn entryOf(arena: Allocator, io: Io, folder: []const u8, name: []const u8) Allocator.Error!?Entry {
    const path = try Io.Dir.path.join(arena, &.{ folder, name });
    const st = Io.Dir.cwd().statFile(io, path, .{}) catch return null;
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    const got = try file.read(arena, bytes);
    var texts: std.ArrayList([]const u8) = .empty;
    for (got.parts) |p| if (p.kind == .text) try texts.append(arena, p.name);
    const root = file.rootOf(bytes);
    return .{
        .name = name,
        .aside = std.mem.endsWith(u8, name, Store.unread_ending),
        .root = root,
        .gone = if (root) |r| r.len != 0 and !there(io, r) else false,
        .written = st.mtime,
        .texts = texts.items,
        .damaged = got.bad.len != 0,
        .hash = std.hash.Wyhash.hash(0, bytes),
    };
}

fn there(io: Io, folder: []const u8) bool {
    Io.Dir.cwd().access(io, folder, .{}) catch return false;
    return true;
}

fn dupe(arena: Allocator, e: *const Entry) Allocator.Error!Entry {
    var to = e.*;
    to.name = try arena.dupe(u8, e.name);
    if (e.root) |r| to.root = try arena.dupe(u8, r);
    const texts = try arena.alloc([]const u8, e.texts.len);
    for (texts, e.texts) |*t, s| t.* = try arena.dupe(u8, s);
    to.texts = texts;
    return to;
}

/// Asks about `e`.
pub fn ask(self: *Listing, e: *const Entry) Allocator.Error!void {
    self.asked = null;
    _ = self.asked_arena.reset(.free_all);
    self.asked = try dupe(self.asked_arena.allocator(), e);
}

pub const DeleteError = Allocator.Error || error{
    /// A window has the session.
    InUse,
    /// It is not the file `hash` was taken of.
    Changed,
    CannotDelete,
};

/// Deletes the file `name`, if its bytes' hash is `hash` still.
pub fn delete(gpa: Allocator, io: Io, folder: []const u8, name: []const u8, hash: u64) DeleteError!void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const path = try Io.Dir.path.join(arena, &.{ folder, name });
    // held to the end, so that no window opens it meanwhile
    const lock: ?Io.File = if (std.mem.endsWith(u8, name, Store.ending)) try Store.lockOf(arena, io, path) else null;
    defer if (lock) |l| l.close(io);
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.FileNotFound => {},
        else => error.CannotDelete,
    };
    if (std.hash.Wyhash.hash(0, bytes) != hash) return error.Changed;
    Io.Dir.cwd().deleteFile(io, path) catch return error.CannotDelete;
    if (lock != null) Store.removeRest(arena, io, path);
}
