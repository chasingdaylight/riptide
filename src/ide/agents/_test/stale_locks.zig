//! Tests: the lock files of RIPTIDEs that no longer run are deleted, the
//! window's own, those of running ones and other editors' are kept (#514).

const std = @import("std");
const stale_locks = @import("../stale_locks.zig");

const testing = std.testing;

/// Processes 3 and 7 run; the rest do not.
fn running(pid: u32) bool {
    return pid == 3 or pid == 7;
}

test "ide agents stale locks: a dead RIPTIDE's lock file goes, the rest stay" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const files = [_][2][]const u8{
        .{ "100.lock", "{\"pid\":2,\"ideName\":\"RIPTIDE\",\"transport\":\"ws\"}" },
        .{ "101.lock", "{\"pid\":3,\"ideName\":\"RIPTIDE\"}" },
        .{ "102.lock", "{\"pid\":4,\"ideName\":\"Visual Studio Code\"}" },
        .{ "103.lock", "not json" },
        .{ "104.lock", "{\"pid\":5,\"ideName\":\"RIPTIDE\",\"workspaceFolders\":[]}" },
        .{ "105.txt", "{\"pid\":6,\"ideName\":\"RIPTIDE\"}" },
        .{ "106.lock", "{\"pid\":8,\"ideName\":\"RIPTIDE\"}" },
    };
    for (files) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    var buf: [256]u8 = undefined;
    const dir = try std.mem.print(&buf, ".zig-cache/tmp/{s}", .{tmp.sub_path});

    // 106.lock is the window's own, its process said not to run in this test
    try stale_locks.remove(testing.allocator, io, dir, "106.lock", "RIPTIDE", running);
    const kept = [_][]const u8{ "101.lock", "102.lock", "103.lock", "105.txt", "106.lock" };
    for (kept) |name| try tmp.dir.access(io, name, .{});
    for ([_][]const u8{ "100.lock", "104.lock" }) |name| try testing.expectError(error.FileNotFound, tmp.dir.access(io, name, .{}));
}
