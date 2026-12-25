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
    try testing.expect(s.upstream_exists);
    // an upstream deleted on the remote has no counts
    const gone = try status.parse(arena.allocator(), "# branch.oid 1234abcd\x00# branch.head dev\x00# branch.upstream origin/dev\x00");
    try testing.expect(!gone.upstream_exists);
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
pub fn query(a: std.mem.Allocator, io: Io, root: []const u8, args: []const []const u8, differs_ok: bool) !git.Query.Outcome {
    var q = try git.Query.start(testing.allocator, io, root, args, .{});
    q.differs_ok = differs_ok;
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

    const out = switch (try query(a, io, root, &status.args, false)) {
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

test "git diff: a hunk's lines and their numbers, and a combined diff's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const out = "diff --git a/a.zig b/a.zig\nindex 1..2 100644\n--- a/a.zig\n+++ b/a.zig\n" ++
        "@@ -3,3 +3,3 @@ fn f() void {\n keep\n-old\n+new\n keep\n\\ No newline at end of file\n";
    const lines = try git.diff.parse(a, out);
    try testing.expectEqual(@as(usize, 10), lines.len);
    try testing.expectEqual(git.diff.Kind.header, lines[3].kind);
    try testing.expectEqual(git.diff.Kind.hunk, lines[4].kind);
    try testing.expectEqual(git.diff.Kind.context, lines[5].kind);
    try testing.expectEqual(@as(?u32, 3), lines[5].old);
    try testing.expectEqual(@as(?u32, 3), lines[5].new);
    try testing.expectEqual(git.diff.Kind.removed, lines[6].kind);
    try testing.expectEqualStrings("old", lines[6].text);
    try testing.expectEqual(@as(?u32, 4), lines[6].old);
    try testing.expectEqual(@as(?u32, null), lines[6].new);
    try testing.expectEqual(@as(u32, 4), lines[6].at);
    try testing.expectEqual(git.diff.Kind.added, lines[7].kind);
    try testing.expectEqual(@as(?u32, 4), lines[7].new);
    try testing.expectEqual(@as(?u32, 5), lines[8].old);
    try testing.expectEqual(git.diff.Kind.note, lines[9].kind);

    // a conflicted file's: a column of marks per parent
    const cc = try git.diff.parse(a, "diff --cc x\n@@@ -1,2 -1,2 +1,4 @@@\n  a\n++<<<<<<< HEAD\n +ours\n- theirs\n");
    try testing.expectEqual(git.diff.Kind.hunk, cc[1].kind);
    try testing.expectEqual(git.diff.Kind.context, cc[2].kind);
    try testing.expectEqualStrings("a", cc[2].text);
    try testing.expectEqual(git.diff.Kind.added, cc[3].kind);
    try testing.expectEqualStrings("<<<<<<< HEAD", cc[3].text);
    try testing.expectEqual(@as(?u32, 2), cc[3].new);
    try testing.expectEqual(git.diff.Kind.added, cc[4].kind);
    try testing.expectEqual(git.diff.Kind.removed, cc[5].kind);
}

fn diffOf(a: std.mem.Allocator, io: Io, root: []const u8, f: git.status.File) ![]const git.diff.Line {
    const out = switch (try query(a, io, root, try git.diff.args(a, f), f.group == .untracked)) {
        .done => |d| d,
        .failed => |e| {
            std.debug.print("git diff failed: {s}\n", .{e});
            return error.TestUnexpectedResult;
        },
        .no_git => return error.SkipZigTest,
    };
    return git.diff.parse(a, out);
}

fn count(lines: []const git.diff.Line, kind: git.diff.Kind) usize {
    var n: usize = 0;
    for (lines) |l| n += @intFromBool(l.kind == kind);
    return n;
}

test "git diff: a changed, a staged and an untracked file's, through git itself" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    try git_repo.init(io, tmp.dir, root, &.{ .{ "a.zig", "one\ntwo\nthree\n" }, .{ "old.txt", "moved\n" } });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "one\n2\nthree\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "c.zig", .data = "new\nfile\n" });
    try git_repo.git(io, root, &.{ "mv", "old.txt", "new.txt" });

    const changed = try diffOf(a, io, root, .{ .group = .changed, .change = .modified, .path = "a.zig" });
    try testing.expectEqual(@as(usize, 1), count(changed, .removed));
    try testing.expectEqual(@as(usize, 1), count(changed, .added));
    for (changed) |l| if (l.kind == .added) {
        try testing.expectEqualStrings("2", l.text);
        try testing.expectEqual(@as(?u32, 2), l.new);
    };

    // a rename, staged, with nothing else changed: no lines
    const staged = try diffOf(a, io, root, .{ .group = .staged, .change = .renamed, .path = "new.txt", .from = "old.txt" });
    try testing.expectEqual(@as(usize, 0), count(staged, .added) + count(staged, .removed));
    try testing.expect(staged.len != 0);

    const untracked = try diffOf(a, io, root, .{ .group = .untracked, .change = .untracked, .path = "c.zig" });
    try testing.expectEqual(@as(usize, 2), count(untracked, .added));
}

test "git blame: each line's commit, and lines not committed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const h1 = "1111111111111111111111111111111111111111";
    const h2 = "2222222222222222222222222222222222222222";
    const zero = "0000000000000000000000000000000000000000";
    const out = h1 ++ " 1 1 2\nauthor Ann\nauthor-time 1000\nsummary first\nfilename a.zig\n\tone\n" ++
        h1 ++ " 2 2\nfilename a.zig\n\ttwo\n" ++
        zero ++ " 3 3 1\nauthor Not Committed Yet\nauthor-time 3000\nsummary Version of a.zig from -\nfilename a.zig\n\tnew\n" ++
        h2 ++ " 3 4 1\nauthor Bo\nauthor-time 2000\nsummary second\nprevious " ++ h1 ++ " a.zig\nfilename a.zig\n\tthree\n";
    const b = try git.blame.parse(a, out);
    try testing.expectEqual(@as(usize, 4), b.lines.len);
    const first = b.lines[0] orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("Ann", first.author);
    try testing.expectEqual(@as(i64, 1000), first.time);
    try testing.expect(b.lines[1] == b.lines[0]);
    try testing.expect(b.lines[2] == null);
    try testing.expectEqualStrings("Bo", (b.lines[3] orelse return error.TestUnexpectedResult).author);
    try testing.expectEqual(@as(i64, 1000), b.oldest);
    try testing.expectEqual(@as(i64, 2000), b.newest);
    try testing.expectError(error.Malformed, git.blame.parse(a, "zz\n"));
}

test "git blame: the text as it is now, given on standard input" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    try git_repo.init(io, tmp.dir, root, &.{.{ "a.zig", "one\ntwo\n" }});

    var q = try git.Query.startFed(testing.allocator, io, root, try git.blame.args(a, "a.zig"), "one\nnew\ntwo\n", .{});
    defer q.deinit();
    const out = for (0..1000) |_| {
        if (try q.poll()) |o| switch (o) {
            .done => |d| break try a.dupe(u8, d),
            .failed => |e| {
                std.debug.print("git blame failed: {s}\n", .{e});
                return error.TestUnexpectedResult;
            },
            .no_git => return error.SkipZigTest,
        };
        try io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    const b = try git.blame.parse(a, out);
    try testing.expectEqual(@as(usize, 3), b.lines.len);
    try testing.expectEqualStrings("Test", (b.lines[0] orelse return error.TestUnexpectedResult).author);
    try testing.expect(b.lines[1] == null);
    try testing.expect(b.lines[2] != null);
}
