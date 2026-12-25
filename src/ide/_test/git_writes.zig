//! Tests: the Git view's changes to a repository the test makes in a
//! temporary folder (#384): files staged and unstaged, a commit with the
//! view's message, discarding and deleting after the question, branches
//! made and switched to, the stash, a push and a pull to and from a bare
//! repository beside it, and a diff's hunks staged, unstaged and discarded.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
const git_view = @import("../git_view.zig");
const git_actions = @import("../git_actions.zig");
const git_diffs = @import("../git_diffs.zig");
const project_mod = @import("../../project/__root__.zig");
const view_tabs = @import("../view_tabs.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const status = project_mod.git.status;

/// Steps until git's status was read `n` times and nothing runs.
fn settle(f: *Fixture, n: u64) !void {
    for (0..2000) |_| {
        try f.step();
        if (f.frame.git.reads >= n and !f.frame.git_writes.busy() and f.frame.git.query == null) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

/// Runs `name` with `string` and waits for it and the status read after it.
fn run(f: *Fixture, name: []const u8, string: []const u8) !void {
    const done = f.frame.git_writes.done;
    const reads = f.frame.git.reads;
    try f.frame.queue.push(name, .{ .string = string });
    for (0..2000) |_| {
        try f.step();
        if (f.frame.git_writes.done > done and f.frame.git.reads > reads and !f.frame.git_writes.busy() and f.frame.git.query == null) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    std.debug.print("{s}: {s}\n", .{ name, f.frame.status });
    return error.TestTimedOut;
}

fn countIn(f: *Fixture, group: anytype) usize {
    return f.frame.git.status.count(group);
}

test "ide git writes: stage, unstage, commit, discard and delete after the question" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rel = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const root = try Io.Dir.cwd().realPathFileAlloc(io, rel, a);
    try git_repo.init(io, tmp.dir, root, &.{ .{ "a.zig", "const a = 1;\n" }, .{ "b.zig", "const b = 1;\n" } });
    try git_repo.configure(io, root);
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 2;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.zig", .data = "const b = 2;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "new.zig", .data = "const n = 1;\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = rel });
    try f.step();
    _ = try view_tabs.show(&f.frame, git_view.name);
    try settle(&f, 1);
    // the repository is the test's own, not the one around it
    const top = try a.dupe(u8, f.frame.git.top.items);
    try testing.expect(std.ascii.eqlIgnoreCase(top, root));
    try testing.expectEqual(@as(usize, 2), countIn(&f, .changed));

    try run(&f, "git_stage", "a.zig");
    try testing.expectEqual(@as(usize, 1), countIn(&f, .staged));
    try run(&f, "git_unstage", "a.zig");
    try testing.expectEqual(@as(usize, 0), countIn(&f, .staged));
    try run(&f, "git_stage_all", "");
    try testing.expectEqual(@as(usize, 3), countIn(&f, .staged));
    try run(&f, "git_unstage", "b.zig");
    try run(&f, "git_unstage", "new.zig");

    // a commit with the message given
    try run(&f, "git_commit", "Change a");
    try testing.expectEqual(@as(usize, 0), countIn(&f, .staged));
    try testing.expectEqual(@as(u64, 1), f.frame.git_writes.messages_done);

    // discarding asks first; No keeps the change, Yes gives it up
    try f.frame.queue.push("git_discard", .{ .string = "b.zig" });
    try f.step();
    try testing.expect(f.frame.git_writes.asking != null);
    try testing.expectEqualStrings("Discard the changes to b.zig?", f.frame.git_writes.question);
    try git_actions.answer(&f.frame, false);
    try testing.expect(f.frame.git_writes.asking == null);
    try testing.expectEqual(@as(usize, 1), countIn(&f, .changed));
    try f.frame.queue.push("git_discard", .{ .string = "b.zig" });
    try f.step();
    const done = f.frame.git_writes.done;
    try git_actions.answer(&f.frame, true);
    try settle(&f, f.frame.git.reads + 1);
    try testing.expect(f.frame.git_writes.done > done);
    try testing.expectEqual(@as(usize, 0), countIn(&f, .changed));
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("const b = 1;\n", try tmp.dir.readFile(io, "b.zig", &buf));

    // an untracked file is deleted, after the question
    try f.frame.queue.push("git_discard", .{ .string = "new.zig" });
    try f.step();
    try testing.expectEqualStrings("Delete new.zig?", f.frame.git_writes.question);
    try git_actions.answer(&f.frame, true);
    try settle(&f, f.frame.git.reads + 1);
    try testing.expectEqual(@as(usize, 0), f.frame.git.status.files.len);
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "new.zig", .{}));
}

test "ide git writes: branches, the stash, and a push and a pull" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    try tmp.dir.createDirPath(io, "work");
    try tmp.dir.createDirPath(io, "remote.git");
    const root = try Io.Dir.path.join(a, &.{ base, "work" });
    const remote = try Io.Dir.path.join(a, &.{ base, "remote.git" });
    var work = try tmp.dir.openDir(io, "work", .{});
    defer work.close(io);
    try git_repo.git(io, remote, &.{ "init", "-q", "--bare" });
    try git_repo.init(io, work, root, &.{.{ "a.zig", "const a = 1;\n" }});
    try git_repo.configure(io, root);
    try git_repo.git(io, root, &.{ "remote", "add", "origin", remote });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    _ = try view_tabs.show(&f.frame, git_view.name);
    try settle(&f, 1);
    try testing.expect(std.ascii.eqlIgnoreCase(f.frame.git.top.items, root));

    // pushed with no upstream: origin's branch of its name, then tracked
    try run(&f, "git_push", "");
    try testing.expectEqualStrings("origin/main", f.frame.git.status.upstream);

    try run(&f, "git_create_branch", "topic");
    try testing.expectEqualStrings("topic", f.frame.git.status.branch);
    try testing.expectEqual(@as(u64, 1), f.frame.git_writes.branches_made);
    try run(&f, "git_switch_branch", "main");
    try testing.expectEqualStrings("main", f.frame.git.status.branch);
    // the list of branches for Switch Branch: the two, and origin/main
    try f.frame.queue.push("git_switch_branch", .{});
    for (0..2000) |_| {
        try f.step();
        if (f.frame.git_writes.branches.len == 3) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expect(f.frame.lister.open);
    f.frame.lister.open = false;

    // stashed and brought back
    try work.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 3;\n" });
    try f.frame.queue.push("refresh_git", .{});
    try settle(&f, f.frame.git.reads + 1);
    try run(&f, "git_stash", "");
    try testing.expectEqual(@as(usize, 0), f.frame.git.status.files.len);
    try run(&f, "git_stash_pop", "");
    try testing.expectEqual(@as(usize, 1), countIn(&f, .changed));

    // a commit pushed from a second clone comes with a pull
    const other = try Io.Dir.path.join(a, &.{ base, "other" });
    try git_repo.git(io, base, &.{ "clone", "-q", remote, "other" });
    var other_dir = try tmp.dir.openDir(io, "other", .{});
    defer other_dir.close(io);
    try other_dir.writeFile(io, .{ .sub_path = "b.zig", .data = "const b = 1;\n" });
    try git_repo.git(io, other, &.{ "add", "-A" });
    try git_repo.git(io, other, &.{ "commit", "-q", "-m", "second" });
    try git_repo.git(io, other, &.{ "push", "-q" });
    try run(&f, "git_stash", "");
    try run(&f, "git_pull", "");
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("const b = 1;\n", try work.readFile(io, "b.zig", &buf));
}

/// Waits for the diff of `key` to be read after `reads` reads; its entry.
fn diffRead(f: *Fixture, key: []const u8, reads: u64) !*git_diffs.Entry {
    for (0..2000) |_| {
        try f.step();
        const e = (try f.frame.git_diffs.get(key)) orelse return error.TestUnexpectedResult;
        if (e.reads > reads and e.query == null and !f.frame.git_writes.busy()) return e;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

/// The index of the `n`th hunk's heading, from 0.
fn hunkAt(e: *const git_diffs.Entry, n: usize) !usize {
    var seen: usize = 0;
    for (e.lines, 0..) |l, i| if (l.kind == .hunk) {
        if (seen == n) return i;
        seen += 1;
    };
    return error.TestUnexpectedResult;
}

test "ide git writes: a hunk staged, unstaged and discarded" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rel = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const root = try Io.Dir.cwd().realPathFileAlloc(io, rel, a);
    const before = "1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\n9\r\n10\r\n11\r\n12\r\n";
    try git_repo.init(io, tmp.dir, root, &.{.{ "a.txt", before }});
    try git_repo.configure(io, root);
    try git_repo.git(io, root, &.{ "config", "core.autocrlf", "false" });
    // two hunks, far enough apart; carriage returns kept in the patch
    const after = "one\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\n9\r\n10\r\n11\r\ntwelve\r\n";
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = after });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = rel });
    try f.step();
    _ = try view_tabs.show(&f.frame, git_view.name);
    try settle(&f, 1);
    try testing.expect(std.ascii.eqlIgnoreCase(f.frame.git.top.items, root));

    const changed: status.File = .{ .group = .changed, .change = .modified, .path = "a.txt" };
    try git_diffs.open(&f.frame, a, changed);
    const key = try git_diffs.keyOf(a, changed);
    var e = try diffRead(&f, key, 0);
    try testing.expectEqual(@as(usize, 2), hunksOf(e));
    const reads = e.reads;
    try run(&f, "git_stage_hunk", try a.print("{d}", .{try hunkAt(e, 1)}));
    try testing.expectEqual(@as(usize, 1), countIn(&f, .staged));
    try testing.expectEqual(@as(usize, 1), countIn(&f, .changed));
    e = try diffRead(&f, key, reads);
    try testing.expectEqual(@as(usize, 1), hunksOf(e));

    const staged: status.File = .{ .group = .staged, .change = .modified, .path = "a.txt" };
    try git_diffs.open(&f.frame, a, staged);
    const staged_key = try git_diffs.keyOf(a, staged);
    const se = try diffRead(&f, staged_key, 0);
    try run(&f, "git_unstage_hunk", try a.print("{d}", .{try hunkAt(se, 0)}));
    try testing.expectEqual(@as(usize, 0), countIn(&f, .staged));

    // discarding a hunk asks first; the other hunk stays (the diff's
    // entry was let go of while its tab was hidden)
    try git_diffs.open(&f.frame, a, changed);
    e = try diffRead(&f, key, 0);
    try testing.expectEqual(@as(usize, 2), hunksOf(e));
    try f.frame.queue.push("git_discard_hunk", .{ .string = try a.print("{d}", .{try hunkAt(e, 0)}) });
    try f.step();
    try testing.expectEqualStrings("Discard this hunk's changes?", f.frame.git_writes.question);
    try git_actions.answer(&f.frame, true);
    try settle(&f, f.frame.git.reads + 1);
    var buf: [128]u8 = undefined;
    try testing.expectEqualStrings("1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\n9\r\n10\r\n11\r\ntwelve\r\n", try tmp.dir.readFile(io, "a.txt", &buf));
}

fn hunksOf(e: *const git_diffs.Entry) usize {
    var n: usize = 0;
    for (e.lines) |l| n += @intFromBool(l.kind == .hunk);
    return n;
}
