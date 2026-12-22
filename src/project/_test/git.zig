//! Tests: git's status read from recorded output, and from a repository
//! made for the test through `git.Query`.

const std = @import("std");
const git = @import("../git/__root__.zig");
const git_repo = @import("git_repo.zig");

const Io = std.Io;
const status = git.status;
const testing = std.testing;

test "git status: the branch and the files by group" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const out = "# branch.oid 1234abcd\x00# branch.head dev\x00# branch.upstream origin/dev\x00# branch.ab +2 -1\x00" ++
        "1 .M N... 100644 100644 100644 aaaa bbbb src/a b.zig\x00" ++
        "1 A. N... 000000 100644 100644 0000 cccc new.zig\x00" ++
        "1 MM N... 100644 100644 100644 aaaa dddd both.zig\x00" ++
        "2 R. N... 100644 100644 100644 eeee eeee R100 moved.zig\x00old.zig\x00" ++
        "u UU N... 100644 100644 100644 100644 1111 2222 3333 fight.zig\x00" ++
        "? notes.txt\x00! zig-out/x\x00";
    const s = try status.parse(arena.allocator(), out);
    try testing.expectEqualStrings("dev", s.branch);
    try testing.expectEqualStrings("1234abcd", s.commit);
    try testing.expectEqualStrings("origin/dev", s.upstream);
    try testing.expectEqual(@as(u32, 2), s.ahead);
    try testing.expectEqual(@as(u32, 1), s.behind);
    try testing.expectEqual(@as(usize, 7), s.files.len);
    try testing.expectEqual(@as(usize, 1), s.count(.conflicted));
    try testing.expectEqual(@as(usize, 3), s.count(.staged));
    try testing.expectEqual(@as(usize, 2), s.count(.changed));
    try testing.expectEqual(@as(usize, 1), s.count(.untracked));
    try testing.expectEqualStrings("fight.zig", s.files[0].path);
    // staged: both, moved, new, by path
    try testing.expectEqualStrings("both.zig", s.files[1].path);
    try testing.expectEqual(status.Change.renamed, s.files[2].change);
    try testing.expectEqualStrings("moved.zig", s.files[2].path);
    try testing.expectEqualStrings("old.zig", s.files[2].from);
    try testing.expectEqual(status.Change.added, s.files[3].change);
    // changed: both again, and a path with a space
    try testing.expectEqualStrings("both.zig", s.files[4].path);
    try testing.expectEqualStrings("src/a b.zig", s.files[5].path);
    try testing.expectEqualStrings("notes.txt", s.files[6].path);

    // before the first commit, and detached
    const first = try status.parse(arena.allocator(), "# branch.oid (initial)\x00# branch.head main\x00");
    try testing.expectEqualStrings("", first.commit);
    try testing.expectEqualStrings("main", first.branch);
    const detached = try status.parse(arena.allocator(), "# branch.oid 99\x00# branch.head (detached)\x00");
    try testing.expectEqualStrings("", detached.branch);
    try testing.expectError(error.Malformed, status.parse(arena.allocator(), "1 M\x00"));
}

/// Runs `args` through a query in `root` until it ends.
pub fn query(a: std.mem.Allocator, io: Io, root: []const u8, args: []const []const u8) !git.Query.Outcome {
    var q = try git.Query.start(testing.allocator, io, root, args, .{});
    defer q.deinit();
    for (0..1000) |_| {
        if (try q.poll()) |o| return switch (o) {
            .done => |d| .{ .done = try a.dupe(u8, d) },
            .failed => |e| .{ .failed = try a.dupe(u8, e) },
            .no_git => .no_git,
        };
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

test "git status: a repository's, through git itself" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    try git_repo.init(io, tmp.dir, root, &.{ .{ "a.zig", "const a = 1;\n" }, .{ "b.zig", "const b = 2;\n" } });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 3;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "c.zig", .data = "const c = 4;\n" });
    try tmp.dir.deleteFile(io, "b.zig");

    const out = switch (try query(a, io, root, &status.args)) {
        .done => |d| d,
        else => return error.TestUnexpectedResult,
    };
    const s = try status.parse(a, out);
    try testing.expectEqualStrings("main", s.branch);
    try testing.expect(s.commit.len != 0);
    try testing.expectEqual(@as(usize, 3), s.files.len);
    try testing.expectEqual(status.Change.modified, s.files[0].change);
    try testing.expectEqual(status.Change.deleted, s.files[1].change);
    try testing.expectEqual(status.Group.untracked, s.files[2].group);
    try testing.expectEqualStrings("c.zig", s.files[2].path);
}
