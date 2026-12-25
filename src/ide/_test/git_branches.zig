//! Tests: the Git view's branches (#719): fetched, one that is only on the
//! remote switched to, and deleted here, after a second question where its
//! commits are nowhere else, and on the remote.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_actions = @import("../git_actions.zig");
const git_commands = @import("../git_commands.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
const git_steps = @import("git_steps.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const run = git_steps.run;

/// Opens the list `command` opens and waits for the branches; the names
/// and details of its rows, `NAME|DETAIL` each, in `arena`.
fn listed(f: *Fixture, arena: std.mem.Allocator, command: []const u8, tag: []const u8) ![]const u8 {
    try f.frame.queue.push(command, .{});
    try f.step();
    for (0..2000) |_| {
        if (f.frame.git_writes.branch_query == null) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
        try f.step();
    } else return error.TestTimedOut;
    try testing.expect(f.frame.lister.open);
    try testing.expectEqualStrings(tag, f.frame.lister.filter_tag);
    f.frame.lister.open = false;
    var out: std.ArrayList(u8) = .empty;
    for (try git_commands.branchItems(&f.frame, arena, tag)) |i| try out.print(arena, "{s}|{s}\n", .{ i.name, i.detail });
    return out.items;
}

/// Answers Yes to the question `question` and waits for what it runs.
fn yes(f: *Fixture, question: []const u8) !void {
    try testing.expect(f.frame.git_writes.asking != null);
    try testing.expectEqualStrings(question, f.frame.git_writes.question);
    const done = f.frame.git_writes.done;
    try git_actions.answer(&f.frame, true);
    try git_steps.wait(f, done);
}

test "ide git branches: fetched, tracked from the remote, and deleted here and there" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r: git_steps.Remote = try .init(io, a, &tmp);
    // someone else pushes a commit to main, and a branch of one
    try tmp.dir.writeFile(io, .{ .sub_path = "other/b.txt", .data = "b\n" });
    try git_repo.git(io, r.other, &.{ "add", "-A" });
    try git_repo.git(io, r.other, &.{ "commit", "-q", "-m", "second" });
    try git_repo.git(io, r.other, &.{ "push", "-q" });
    try git_repo.git(io, r.other, &.{ "switch", "-q", "-c", "topic/two" });
    try git_repo.git(io, r.other, &.{ "commit", "-q", "--allow-empty", "-m", "third" });
    try git_repo.git(io, r.other, &.{ "push", "-q", "-u", "origin", "HEAD" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try git_steps.open(&f, r.root);
    try testing.expectEqual(@as(u32, 0), f.frame.git.status.behind);
    try testing.expectEqualStrings("main|checked out\n", try listed(&f, a, "git_switch_branch", git_commands.branches_tag));

    try run(&f, "git_fetch", "");
    try testing.expectEqualStrings("Fetching: done", f.frame.status);
    try testing.expectEqual(@as(u32, 1), f.frame.git.status.behind);
    try testing.expectEqualStrings("main|checked out\norigin/topic/two|only on the remote\n", try listed(&f, a, "git_switch_branch", git_commands.branches_tag));

    // a local branch that tracks it
    try run(&f, "git_switch_branch", "refs/remotes/origin/topic/two");
    try testing.expectEqualStrings("topic/two", f.frame.git.status.branch);
    try testing.expectEqualStrings("origin/topic/two", f.frame.git.status.upstream);
    try testing.expectEqualStrings("main|\ntopic/two|checked out\n", try listed(&f, a, "git_switch_branch", git_commands.branches_tag));
    try testing.expectEqualStrings("main|\norigin/main|on the remote\norigin/topic/two|on the remote\n", try listed(&f, a, "git_delete_branch", git_commands.delete_tag));

    // a commit that is nowhere else: git refuses, and it is asked about again
    try git_repo.git(io, r.root, &.{ "commit", "-q", "--allow-empty", "-m", "fourth" });
    try run(&f, "git_switch_branch", "main");
    try f.frame.queue.push("git_delete_branch", .{ .string = "topic/two" });
    try f.step();
    try yes(&f, "Delete the branch topic/two?");
    try yes(&f, "topic/two is not fully merged. Delete it anyway?");
    try testing.expectEqualStrings("Deleting the branch: done", f.frame.status);
    try testing.expectEqualStrings("main|checked out\norigin/topic/two|only on the remote\n", try listed(&f, a, "git_switch_branch", git_commands.branches_tag));

    // and on the remote
    try f.frame.queue.push("git_delete_branch", .{ .string = "refs/remotes/origin/topic/two" });
    try f.step();
    try yes(&f, "Delete the branch topic/two on origin?");
    try testing.expectEqualStrings("origin/main|on the remote\n", try listed(&f, a, "git_delete_branch", git_commands.delete_tag));
    try testing.expectEqualStrings("main\n", try git_repo.output(io, a, r.remote, &.{ "for-each-ref", "--format=%(refname:short)", "refs/heads" }));
}
