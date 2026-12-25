//! Tests: the Git view against a repository someone else pushes to: a
//! push refused, a pull that stops at a conflict, the merge concluded with
//! nothing staged, each failure's reason in the status bar; and the
//! message and the new branch's name typed into their fields in turn.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
const git_view = @import("../git_view.zig");
const view_tabs = @import("../view_tabs.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// Steps until an action after the first `done` ended and the status was
/// read after it.
fn wait(f: *Fixture, done: u64) !void {
    const w = &f.frame.git_writes;
    const g = &f.frame.git;
    for (0..2000) |_| {
        try f.step();
        if (w.done > done and !w.busy() and !g.refresh and g.query == null and g.state == .read) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    std.debug.print("status: {s}\n", .{f.frame.status});
    return error.TestTimedOut;
}

fn run(f: *Fixture, name: []const u8, string: []const u8) !void {
    const done = f.frame.git_writes.done;
    try f.frame.queue.push(name, .{ .string = string });
    try wait(f, done);
}

/// Opens the repository at `root` with the Git view shown and its status read.
fn open(f: *Fixture, root: []const u8) !void {
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    _ = try view_tabs.show(&f.frame, git_view.name);
    for (0..2000) |_| {
        try f.step();
        if (f.frame.git.reads >= 1 and f.frame.git.query == null) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    // the repository is the test's own, not the one around it
    try testing.expect(std.ascii.eqlIgnoreCase(f.frame.git.top.items, root));
}

fn doubleClick(f: *Fixture, field: []const u8) !void {
    const p = try f.center(field);
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    for (0..2) |_| {
        try f.h.press(.left);
        try f.step();
        try f.h.release(.left);
        try f.step();
    }
    try f.step();
}

test "ide git merges: a push refused, a conflict, and the merge concluded with nothing staged" {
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
    const other = try Io.Dir.path.join(a, &.{ base, "other" });
    var work = try tmp.dir.openDir(io, "work", .{});
    defer work.close(io);
    try git_repo.git(io, remote, &.{ "init", "-q", "--bare" });
    try git_repo.init(io, work, root, &.{.{ "a.txt", "one\n" }});
    try git_repo.configure(io, root);
    try git_repo.git(io, root, &.{ "config", "pull.rebase", "false" });
    try git_repo.git(io, root, &.{ "remote", "add", "origin", remote });
    try git_repo.git(io, root, &.{ "push", "-q", "-u", "origin", "HEAD" });
    try git_repo.git(io, base, &.{ "clone", "-q", remote, "other" });
    try tmp.dir.writeFile(io, .{ .sub_path = "other/a.txt", .data = "theirs\n" });
    try git_repo.git(io, other, &.{ "commit", "-q", "-a", "-m", "theirs" });
    try git_repo.git(io, other, &.{ "push", "-q" });
    try work.writeFile(io, .{ .sub_path = "a.txt", .data = "ours\n" });
    try git_repo.git(io, root, &.{ "commit", "-q", "-a", "-m", "ours" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try open(&f, root);

    try run(&f, "git_push", "");
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "git failed: ! [rejected]"));
    // nothing staged, and no merge to conclude
    try run(&f, "git_commit", "Nothing");
    try testing.expectEqualStrings("Nothing is staged to commit", f.frame.status);

    try run(&f, "git_pull", "");
    try testing.expectEqualStrings("git failed: Automatic merge failed; fix conflicts and then commit the result.", f.frame.status);
    try testing.expectEqual(@as(usize, 1), f.frame.git.status.count(.conflicted));

    // resolved as ours: no file is left staged, and the merge is still to be committed
    try work.writeFile(io, .{ .sub_path = "a.txt", .data = "ours\n" });
    try run(&f, "git_stage_all", "");
    try testing.expectEqual(@as(usize, 0), f.frame.git.status.files.len);
    try run(&f, "git_commit", "Merge theirs");
    try testing.expectEqualStrings("Committing: done", f.frame.status);
    try run(&f, "git_push", "");
    try testing.expectEqual(@as(u32, 0), f.frame.git.status.ahead);
    try testing.expectEqual(@as(u32, 0), f.frame.git.status.behind);
}

test "ide git merges: the message, then a new branch's name, typed into their fields" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    try git_repo.init(io, tmp.dir, root, &.{.{ "a.txt", "one\n" }});
    try git_repo.configure(io, root);
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "two\n" });
    try git_repo.git(io, root, &.{ "add", "-A" });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1000, .y = 700 };
    try open(&f, root);

    // the list's cursor on the file: Return in a field is the field's
    try f.key(.down, 0);
    try doubleClick(&f, "###git_git_commit");
    try f.typeText("Second");
    var done = f.frame.git_writes.done;
    try f.key(.@"return", 0);
    try wait(&f, done);
    try testing.expectEqual(@as(u64, 1), f.frame.git_writes.commits);

    try doubleClick(&f, "###git_git_create_branch");
    try f.typeText("topic/one");
    done = f.frame.git_writes.done;
    try f.key(.@"return", 0);
    try wait(&f, done);
    try testing.expectEqualStrings("topic/one", f.frame.git.status.branch);
}
