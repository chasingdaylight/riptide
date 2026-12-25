//! Tests: what a stopped git command leaves in git's folder, read (#742);
//! the stops themselves are tried in the Git view's tests.

const std = @import("std");
const UnderWay = @import("../git/UnderWay.zig");

const testing = std.testing;

test "git under way: the subject of git's message, and what a list of commits left is of" {
    try testing.expectEqualStrings("Fix it", UnderWay.subject("\n# a comment\r\n  Fix it\r\n\nmore\n"));
    try testing.expectEqualStrings("", UnderWay.subject("# only\n#comments\n"));
    try testing.expectEqual(UnderWay.Kind.cherry_pick, UnderWay.sequenced("pick 1234 one\npick 5678 two\n"));
    try testing.expectEqual(UnderWay.Kind.revert, UnderWay.sequenced("revert 1234 one\n"));
    try testing.expectEqual(null, UnderWay.sequenced(""));
    try testing.expectEqual(null, UnderWay.sequenced("exec make\n"));
}

test "git under way: a rebase by its folders, `git am` left out" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try std.Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    try testing.expectEqual(null, try UnderWay.read(a, io, ""));
    try testing.expectEqual(null, try UnderWay.read(a, io, root));

    // left by a rebase that ended
    try tmp.dir.writeFile(io, .{ .sub_path = "REBASE_HEAD", .data = "1234\n" });
    try testing.expectEqual(null, try UnderWay.read(a, io, root));

    try tmp.dir.createDirPath(io, "rebase-apply");
    try tmp.dir.writeFile(io, .{ .sub_path = "rebase-apply/next", .data = "2\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "rebase-apply/last", .data = "5\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "rebase-apply/head-name", .data = "refs/heads/feature/x\n" });
    const u = try UnderWay.read(a, io, root) orelse return error.TestUnexpectedResult;
    try testing.expect(u.kind == .rebase and u.step == 2 and u.steps == 5);
    try testing.expectEqualStrings("feature/x", u.branch);
    try tmp.dir.writeFile(io, .{ .sub_path = "rebase-apply/applying", .data = "" });
    try testing.expectEqual(null, try UnderWay.read(a, io, root));

    // a commit rather than a branch; its picks are part of it
    try tmp.dir.createDirPath(io, "rebase-merge");
    try tmp.dir.writeFile(io, .{ .sub_path = "rebase-merge/head-name", .data = "detached HEAD\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "CHERRY_PICK_HEAD", .data = "1234\n" });
    const v = try UnderWay.read(a, io, root) orelse return error.TestUnexpectedResult;
    try testing.expect(v.kind == .rebase and v.step == 0 and v.branch.len == 0);
}
