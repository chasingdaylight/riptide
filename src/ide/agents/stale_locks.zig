//! The lock files that RIPTIDEs killed or crashed left in Claude Code's
//! `ide` folder (#514): a lock file whose `ideName` is RIPTIDE's and whose
//! `pid` is no running process is deleted when a RIPTIDE writes its own,
//! so that Claude Code does not list a RIPTIDE that is not there. Other
//! editors' lock files are left alone.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// Whether the process `pid` runs; given by the window (a Windows call).
pub const Running = *const fn (pid: u32) bool;

/// What is read of a lock file; the rest is ignored.
const Lock = struct { pid: ?u32 = null, ideName: ?[]const u8 = null };

/// Deletes the lock files of `ide_dir` but `own` (a name in it) whose
/// `ideName` is `ide_name` and whose process does not run; what cannot be
/// read is left.
pub fn remove(gpa: Allocator, io: Io, ide_dir: []const u8, own: []const u8, ide_name: []const u8, running: Running) Allocator.Error!void {
    var d = Io.Dir.cwd().openDir(io, ide_dir, .{ .iterate = true }) catch return;
    defer d.close(io);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var stale: std.ArrayList([]const u8) = .empty;
    var it = d.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".lock") or std.mem.eql(u8, entry.name, own)) continue;
        const text = d.readFileAlloc(io, entry.name, arena, .limited(1 << 16)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        const lock = std.json.parseFromSliceLeaky(Lock, arena, text, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        const name = lock.ideName orelse continue;
        const pid = lock.pid orelse continue;
        if (!std.mem.eql(u8, name, ide_name) or running(pid)) continue;
        try stale.append(arena, try arena.dupe(u8, entry.name));
    }
    for (stale.items) |name| d.deleteFile(io, name) catch {};
}

test {
    _ = @import("_test/stale_locks.zig");
}
