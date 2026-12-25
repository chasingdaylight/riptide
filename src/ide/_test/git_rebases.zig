//! Tests: a rebase, a cherry-pick and a revert that stopped at a conflict,
//! shown in the Git view and gone on with, skipped or aborted (#742),
//! whatever editor git's settings name; and a pull that rebases.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_actions = @import("../git_actions.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
const git_steps = @import("git_steps.zig");
const project_mod = @import("../../project/__root__.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const UnderWay = project_mod.git.UnderWay;
const open = git_steps.open;
const run = git_steps.run;

/// A repository whose `topic` has two commits by someone else, `theirs` and
/// `more`, on `a.txt`, which `main` changed too; `editor` would fail.
const Repo = struct {
    tmp: testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    root: []const u8,

    fn init(self: *Repo) !void {
        self.tmp = testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.arena = .init(testing.allocator);
        errdefer self.arena.deinit();
        const io = testing.io;
        const a = self.arena.allocator();
        self.root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{self.tmp.sub_path}), a);
        try git_repo.init(io, self.tmp.dir, self.root, &.{.{ "a.txt", "one\n" }});
        try git_repo.configure(io, self.root);
        try self.git(&.{ "config", "core.editor", "false" });
        try self.git(&.{ "switch", "-q", "-c", "topic" });
        for ([_][]const u8{ "theirs", "more" }) |m| {
            try self.write(try a.print("{s}\n", .{m}));
            try self.git(&.{ "commit", "-q", "-a", "--author", "Someone <someone@example.com>", "-m", m });
        }
        try self.git(&.{ "switch", "-q", "main" });
        try self.write("ours\n");
        try self.git(&.{ "commit", "-q", "-a", "-m", "ours" });
    }

    fn deinit(self: *Repo) void {
        self.arena.deinit();
        self.tmp.cleanup();
    }

    fn git(self: *Repo, args: []const []const u8) !void {
        try git_repo.git(testing.io, self.root, args);
    }

    fn write(self: *Repo, text: []const u8) !void {
        try self.tmp.dir.writeFile(testing.io, .{ .sub_path = "a.txt", .data = text });
    }

    /// The commits `range`, the newest first, as `format` writes each.
    fn log(self: *Repo, format: []const u8, range: []const u8) ![]const u8 {
        const out = try git_repo.output(testing.io, self.arena.allocator(), self.root, &.{ "log", format, range });
        return std.mem.trimEnd(u8, out, "\n");
    }
};

/// Runs `args`, which stop at a conflict, as a terminal would, then has the
/// view read the status.
fn stopAt(f: *Fixture, r: *Repo, args: []const []const u8) !UnderWay {
    try git_repo.fails(testing.io, r.root, args);
    const reads = f.frame.git.reads;
    try f.frame.queue.push("refresh_git", .{});
    for (0..2000) |_| {
        try f.step();
        if (f.frame.git.reads > reads) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try f.step();
    return f.frame.git.under_way orelse error.TestUnexpectedResult;
}

/// Runs `name`, which asks `question` first, and says yes.
fn runAsked(f: *Fixture, name: []const u8, question: []const u8) !void {
    const done = f.frame.git_writes.done;
    try f.frame.queue.push(name, .{});
    try f.step();
    try testing.expectEqualStrings(question, f.frame.git_writes.question);
    try git_actions.answer(&f.frame, true);
    try git_steps.wait(f, done);
}

test "ide git rebases: a rebase gone on with, a commit skipped, and one aborted" {
    var r: Repo = undefined;
    try r.init();
    defer r.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1600, .y = 700 };
    try open(&f, r.root);
    try f.frame.queue.push("git_continue", .{});
    try f.step();
    try testing.expectEqualStrings("Nothing is under way", f.frame.status);

    try r.git(&.{ "switch", "-q", "topic" });
    var u = try stopAt(&f, &r, &.{ "rebase", "-q", "main" });
    try testing.expect(u.kind == .rebase and u.step == 1 and u.steps == 2);
    try testing.expectEqualStrings("topic", u.branch);
    for ([_][]const u8{ "Continue Rebase###git_continue_", "###git_skip_", "Abort Rebase###git_abort_" }) |b| _ = try f.center(b);
    // git's message is not offered, as Commit would not keep the author
    try f.frame.queue.push("git_commit", .{});
    try f.step();
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Continue commits with the message and author"));
    try testing.expect(!f.frame.git_writes.busy());

    try runAsked(&f, "git_abort", "Abort the rebase?");
    try testing.expect(f.frame.git.under_way == null);
    try testing.expectEqualStrings("topic", f.frame.git.status.branch);

    // the conflict left as it is, then resolved; the second commit conflicts too
    _ = try stopAt(&f, &r, &.{ "rebase", "-q", "main" });
    try run(&f, "git_continue", "");
    try testing.expectEqualStrings("Resolve and stage the files in conflict first", f.frame.status);
    try r.write("both\n");
    try run(&f, "git_stage_all", "");
    try run(&f, "git_continue", "");
    u = f.frame.git.under_way orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u32, 2), u.step);
    try testing.expectEqual(@as(u64, 2), f.frame.git_writes.messages_done);
    try runAsked(&f, "git_skip", "Skip this commit?");
    try testing.expectEqualStrings("Skipping the commit: done", f.frame.status);
    try testing.expect(f.frame.git.under_way == null);
    try testing.expectEqualStrings("topic", f.frame.git.status.branch);
    try testing.expectEqualStrings("theirs by Someone\nours by Test\nfirst by Test", try r.log("--format=%s by %an", "topic"));
}

test "ide git rebases: a cherry-pick of two and a revert, committed, gone on with, skipped and aborted" {
    var r: Repo = undefined;
    try r.init();
    defer r.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1600, .y = 700 };
    try open(&f, r.root);

    var u = try stopAt(&f, &r, &.{ "cherry-pick", "topic~2..topic" });
    try testing.expect(u.kind == .cherry_pick);
    try testing.expectEqualStrings("theirs", u.message);
    _ = try f.center("Continue Cherry-Pick###git_continue_");
    try r.write("both\n");
    try run(&f, "git_stage_all", "");
    // committed by hand with git's message: the other commit is still to come
    try run(&f, "git_commit", "");
    try testing.expectEqualStrings("Committing the cherry-pick: done", f.frame.status);
    u = f.frame.git.under_way orelse return error.TestUnexpectedResult;
    try testing.expect(u.kind == .cherry_pick and u.message.len == 0);
    try run(&f, "git_continue", "");
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "git failed (see Output): CONFLICT (content)"));
    u = f.frame.git.under_way orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("more", u.message);
    try runAsked(&f, "git_skip", "Skip this commit?");
    try testing.expect(f.frame.git.under_way == null);
    try testing.expectEqualStrings("theirs by Someone", try r.log("--format=%s by %an", "HEAD~1..HEAD"));

    // a revert of the commit before the last conflicts with the last
    u = try stopAt(&f, &r, &.{ "revert", "--no-edit", "HEAD~1" });
    try testing.expect(u.kind == .revert);
    try testing.expectEqualStrings("Revert \"ours\"", u.message);
    _ = try f.center("Abort Revert###git_abort_");
    try runAsked(&f, "git_abort", "Abort the revert?");
    try testing.expect(f.frame.git.under_way == null);
    _ = try stopAt(&f, &r, &.{ "revert", "--no-edit", "HEAD~1" });
    try r.write("neither\n");
    try run(&f, "git_stage_all", "");
    try run(&f, "git_continue", "");
    try testing.expectEqualStrings("Continuing the revert: done", f.frame.status);
    try testing.expect(f.frame.git.under_way == null);
    // without git's comments on the conflict
    try testing.expect(std.mem.startsWith(u8, try r.log("--format=%B", "HEAD~1..HEAD"), "Revert \"ours\"\n\nThis reverts commit "));
    try testing.expect(std.mem.find(u8, try r.log("--format=%B", "HEAD~1..HEAD"), "Conflicts") == null);
}

test "ide git rebases: a pull that rebases stops in a rebase" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const r: git_steps.Remote = try .init(io, arena.allocator(), &tmp);
    try git_repo.git(io, r.root, &.{ "config", "pull.rebase", "true" });
    try tmp.dir.writeFile(io, .{ .sub_path = "other/a.txt", .data = "theirs\n" });
    try git_repo.git(io, r.other, &.{ "commit", "-q", "-a", "-m", "theirs" });
    try git_repo.git(io, r.other, &.{ "push", "-q" });
    try tmp.dir.writeFile(io, .{ .sub_path = "work/a.txt", .data = "ours\n" });
    try git_repo.git(io, r.root, &.{ "commit", "-q", "-a", "-m", "ours" });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try open(&f, r.root);
    try run(&f, "git_pull", "");
    const u = f.frame.git.under_way orelse return error.TestUnexpectedResult;
    try testing.expect(u.kind == .rebase);
    try testing.expectEqualStrings("main", u.branch);
    try runAsked(&f, "git_abort", "Abort the rebase?");
    try testing.expectEqualStrings("main", f.frame.git.status.branch);
}
