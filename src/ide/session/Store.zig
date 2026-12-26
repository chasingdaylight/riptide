//! A project's session file on disk (#772; `docs/design.md`, "Reopening as
//! it was left"), which one window at a time has: it holds the lock on a
//! file beside it, which the system lets go of however the program ends.
//! The file is never written in place: a new one is written whole beside
//! it and renamed over it, so that whenever the program ends there is the
//! old one or the new.

const std = @import("std");
const file = @import("file.zig");
const samePath = @import("../../project/__root__.zig").CompileCommands.samePath;

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Store = @This();

pub const ending = ".riptide_session";
/// Of the folder beside the user's file.
pub const folder_ending = ".riptide_sessions";
const user_ending = ".riptide_user";
/// Of the files beside one: the next one while it is written, the lock, the
/// note that it is being opened, and what was kept of one that could not be
/// read.
const new_ending = ".new";
const lock_ending = ".lock";
const note_ending = ".opening";
pub const unread_ending = ".unread";

gpa: Allocator,
/// The project's folder; empty for the window without one.
root: []const u8,
path: []const u8,
lock: Io.File,
/// Set where what the file has was neither taken nor kept aside: it is not
/// to be written over.
blocked: bool = false,

/// The folder of the sessions of the user's file `user_path`, in `arena`:
/// beside it, and only in the user's profile folder, as a text not saved
/// may hold anything; null where there is none.
pub fn folderFor(arena: Allocator, io: Io, environ: *const std.process.Environ.Map, user_path: ?[]const u8) Allocator.Error!?[]const u8 {
    const given = user_path orelse return null;
    const home = environ.get("USERPROFILE") orelse return null;
    if (!Io.Dir.path.isAbsolute(home)) return null;
    const cwd = std.process.currentPathAlloc(io, arena) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    const profile = try Io.Dir.path.resolveAlloc(arena, &.{home});
    const path = try Io.Dir.path.resolveAlloc(arena, &.{ cwd, given });
    if (path.len <= profile.len or !samePath(path[0..profile.len], profile)) return null;
    if (!Io.Dir.path.isSep(path[profile.len]) and !Io.Dir.path.isSep(profile[profile.len - 1])) return null;
    const stem = if (std.mem.endsWith(u8, path, user_ending)) path[0 .. path.len - user_ending.len] else path;
    return try std.mem.concat(arena, u8, &.{ stem, folder_ending });
}

/// The path of the file for the project `root` in `folder`: the project's
/// name, for people, and a hash of its path.
pub fn pathOf(gpa: Allocator, folder: []const u8, root: []const u8) Allocator.Error![]u8 {
    if (root.len == 0) return std.mem.concat(gpa, u8, &.{ folder, Io.Dir.path.sep_str, "no project", ending });
    var h: std.hash.Wyhash = .init(0);
    for (root) |c| h.update(&.{if (c == '\\') '/' else std.ascii.toLower(c)});
    var name = Io.Dir.path.basename(root);
    if (name.len > 60) {
        var n: usize = 60;
        while (n > 0 and name[n] & 0xc0 == 0x80) n -= 1;
        name = name[0..n];
    }
    // a drive's root has no name
    if (name.len == 0 or std.mem.findAny(u8, name, "\\/:") != null) name = "folder";
    return gpa.print("{s}{s}{s}-{x:0>16}{s}", .{ folder, Io.Dir.path.sep_str, name, h.final(), ending });
}

pub const OpenError = Allocator.Error || error{
    /// Another window has it.
    InUse,
    /// The folder or the lock cannot be made.
    CannotOpen,
};

/// The session of `root` in `folder`, for this window alone until `close`.
pub fn open(gpa: Allocator, io: Io, folder: []const u8, root: []const u8) OpenError!Store {
    const own_root = try gpa.dupe(u8, root);
    errdefer gpa.free(own_root);
    const path = try pathOf(gpa, folder, root);
    errdefer gpa.free(path);
    Io.Dir.cwd().createDirPath(io, folder) catch return error.CannotOpen;
    const lock = lockFile(gpa, io, path) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.WouldBlock => error.InUse,
        else => error.CannotOpen,
    };
    return .{ .gpa = gpa, .root = own_root, .path = path, .lock = lock };
}

/// The lock of the session's file `path`, held until it is closed.
fn lockFile(gpa: Allocator, io: Io, path: []const u8) !Io.File {
    const lock_path = try beside(gpa, path, lock_ending);
    defer gpa.free(lock_path);
    return Io.Dir.cwd().createFile(io, lock_path, .{ .truncate = false, .lock = .exclusive, .lock_nonblocking = true });
}

/// `lockFile`, to delete the session's file `path`.
pub fn lockOf(gpa: Allocator, io: Io, path: []const u8) (Allocator.Error || error{ InUse, CannotDelete })!Io.File {
    return lockFile(gpa, io, path) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.WouldBlock => error.InUse,
        else => error.CannotDelete,
    };
}

/// Lets another window have it. The lock's file stays, as one that goes
/// while another window opens it would lock nothing.
pub fn close(self: *Store, io: Io) void {
    self.lock.close(io);
    self.forget();
}

/// Lets go of all but the lock, which another interface has now.
pub fn forget(self: *Store) void {
    self.gpa.free(self.root);
    self.gpa.free(self.path);
}

pub const ReadError = Allocator.Error || error{CannotRead};

/// The file's bytes in `arena`; null for none.
pub fn read(self: *const Store, arena: Allocator, io: Io) ReadError!?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(io, self.path, arena, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.FileNotFound => null,
        else => error.CannotRead,
    };
}

/// Whether there is a file for `root` in `folder`.
pub fn exists(arena: Allocator, io: Io, folder: []const u8, root: []const u8) Allocator.Error!bool {
    Io.Dir.cwd().access(io, try pathOf(arena, folder, root), .{}) catch return false;
    return true;
}

/// Puts a file of `bytes` in place of the one there; where it fails, that
/// one is as it was.
pub fn write(gpa: Allocator, io: Io, path: []const u8, bytes: []const u8) (Allocator.Error || error{CannotWrite})!void {
    const new = try beside(gpa, path, new_ending);
    defer gpa.free(new);
    writeNew(io, new, bytes) catch {
        Io.Dir.cwd().deleteFile(io, new) catch {};
        return error.CannotWrite;
    };
    Io.Dir.cwd().rename(new, .cwd(), path, io) catch {
        Io.Dir.cwd().deleteFile(io, new) catch {};
        return error.CannotWrite;
    };
}

/// Writes the file whole and has it on the disk.
fn writeNew(io: Io, path: []const u8, bytes: []const u8) !void {
    const f = try Io.Dir.cwd().createFile(io, path, .{});
    defer f.close(io);
    try f.writeStreamingAll(io, bytes);
    try f.sync(io);
}

/// Keeps `bytes`, the file's, in one of its own beside it, named by what is
/// in it, so that none is written over; its path in `arena`.
pub fn aside(self: *const Store, arena: Allocator, io: Io, bytes: []const u8) (Allocator.Error || error{CannotWrite})![]const u8 {
    const path = try arena.print("{s}.{x:0>16}{s}", .{ self.path, std.hash.Wyhash.hash(0, bytes), unread_ending });
    try write(self.gpa, io, path, bytes);
    return path;
}

/// Notes that the file is about to be opened, until `opened`; how many
/// times that was begun before without it.
pub fn opening(self: *const Store, arena: Allocator, io: Io) Allocator.Error!usize {
    const path = try beside(arena, self.path, note_ending);
    const before = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(8)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => "",
    };
    const n = before.len;
    // without the note it is opened as if nothing had failed
    Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = "111"[0..@min(n + 1, 3)] }) catch {};
    return n;
}

pub fn opened(self: *const Store, io: Io) void {
    removeBeside(self.gpa, io, self.path, note_ending);
}

/// Deletes the file, and what is left of a write of it.
pub fn remove(self: *const Store, io: Io) void {
    Io.Dir.cwd().deleteFile(io, self.path) catch {};
    removeRest(self.gpa, io, self.path);
}

/// Deletes what is beside the session's file `path` but the lock.
pub fn removeRest(gpa: Allocator, io: Io, path: []const u8) void {
    for ([_][]const u8{ new_ending, note_ending }) |with| removeBeside(gpa, io, path, with);
}

fn removeBeside(gpa: Allocator, io: Io, path: []const u8, with: []const u8) void {
    const p = beside(gpa, path, with) catch return;
    defer gpa.free(p);
    Io.Dir.cwd().deleteFile(io, p) catch {};
}

fn beside(gpa: Allocator, path: []const u8, with: []const u8) Allocator.Error![]u8 {
    return std.mem.concat(gpa, u8, &.{ path, with });
}

/// The project of the session written last in `folder`, in `arena`; null
/// where there is none.
pub fn newest(arena: Allocator, io: Io, folder: []const u8) Allocator.Error!?[]const u8 {
    var dir = Io.Dir.cwd().openDir(io, folder, .{ .iterate = true }) catch return null;
    defer dir.close(io);
    var found: ?struct { mtime: i96, root: []const u8 } = null;
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (!std.mem.endsWith(u8, e.name, ending)) continue;
        const st = dir.statFile(io, e.name, .{}) catch continue;
        if (found) |f| if (st.mtime.nanoseconds <= f.mtime) continue;
        const root = try rootIn(arena, io, dir, e.name) orelse continue;
        found = .{ .mtime = st.mtime.nanoseconds, .root = root };
    }
    return if (found) |f| f.root else null;
}

/// The project the file `name` in `dir` is of.
fn rootIn(arena: Allocator, io: Io, dir: Io.Dir, name: []const u8) Allocator.Error!?[]const u8 {
    const f = dir.openFile(io, name, .{}) catch return null;
    defer f.close(io);
    // its first lines
    const head = try arena.alloc(u8, Io.Dir.max_path_bytes);
    const n = f.readPositionalAll(io, head, 0) catch return null;
    return file.rootOf(head[0..n]);
}
