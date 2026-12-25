//! Tests: the Git view against a repository someone else pushes to: a
//! push refused, a pull that stops at a conflict, the merge concluded with
//! nothing staged, with git's own message, or aborted, each failure's reason in the status bar; and the
//! message and the new branch's name typed into their fields in turn.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_actions = @import("../git_actions.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
const git_steps = @import("git_steps.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const open = git_steps.open;
const run = git_steps.run;
const wait = git_steps.wait;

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
    const r: git_steps.Remote = try .init(io, a, &tmp);
    const root = r.root;
    const other = r.other;
    var work = try tmp.dir.openDir(io, "work", .{});
    defer work.close(io);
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
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "git failed (see Output): ! [rejected]"));
    // nothing staged, and no merge to conclude
    try run(&f, "git_commit", "Nothing");
    try testing.expectEqualStrings("Nothing is staged to commit", f.frame.status);

    try run(&f, "git_pull", "");
    try testing.expectEqualStrings("git failed (see Output): Automatic merge failed; fix conflicts and then commit the result.", f.frame.status);
    try testing.expectEqual(@as(usize, 1), f.frame.git.status.count(.conflicted));
    try testing.expect(f.frame.git.merging != null);
    // all git said, after its command
    const said = try f.frame.output.buf.slice(a, .{ .min = 0, .max = f.frame.output.buf.len() });
    try testing.expect(std.mem.find(u8, said, "git push -q failed:\n") != null);
    try testing.expect(std.mem.find(u8, said, "git pull -q failed:\n") != null);
    try testing.expect(std.mem.find(u8, said, "CONFLICT (content): Merge conflict in a.txt\n") != null);

    // resolved as ours: no file is left staged, and the merge is still to be committed
    try work.writeFile(io, .{ .sub_path = "a.txt", .data = "ours\n" });
    try run(&f, "git_stage_all", "");
    try testing.expectEqual(@as(usize, 0), f.frame.git.status.files.len);
    try run(&f, "git_commit", "Merge theirs");
    try testing.expectEqualStrings("Committing: done", f.frame.status);
    try testing.expect(f.frame.git.merging == null);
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
    try testing.expectEqual(@as(u64, 1), f.frame.git_writes.messages_done);

    try doubleClick(&f, "###git_git_create_branch");
    try f.typeText("topic/one");
    done = f.frame.git_writes.done;
    try f.key(.@"return", 0);
    try wait(&f, done);
    try testing.expectEqualStrings("topic/one", f.frame.git.status.branch);
}

test "ide git merges: a merge under way shown, aborted, then concluded with git's message" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try arena.allocator().print(".zig-cache/tmp/{s}", .{tmp.sub_path}), arena.allocator());
    try git_repo.init(io, tmp.dir, root, &.{.{ "a.txt", "one\n" }});
    try git_repo.configure(io, root);
    try git_repo.git(io, root, &.{ "switch", "-q", "-c", "topic" });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "theirs\n" });
    try git_repo.git(io, root, &.{ "commit", "-q", "-a", "-m", "theirs" });
    try git_repo.git(io, root, &.{ "switch", "-q", "main" });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "ours\n" });
    try git_repo.git(io, root, &.{ "commit", "-q", "-a", "-m", "ours" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1400, .y = 700 };
    try open(&f, root);
    try testing.expect(f.frame.git.merging == null);
    try testing.expectError(error.TestUnexpectedResult, f.center("###git_abort_merge_"));
    try f.frame.queue.push("git_abort_merge", .{});
    try f.step();
    try testing.expectEqualStrings("No merge is under way", f.frame.status);

    for (0..2) |round| {
        // as a merge in a terminal would: git fails, as it stops at the conflict
        try git_repo.fails(io, root, &.{ "merge", "-q", "topic" });
        const reads = f.frame.git.reads;
        try f.frame.queue.push("refresh_git", .{});
        for (0..2000) |_| {
            try f.step();
            if (f.frame.git.reads > reads) break;
            try io.sleep(.fromMilliseconds(10), .awake);
        } else return error.TestTimedOut;
        try testing.expectEqualStrings("Merge branch 'topic'", f.frame.git.merging orelse return error.TestUnexpectedResult);
        try f.step();
        _ = try f.center("###git_abort_merge_");
        if (round != 0) break;
        try f.frame.queue.push("git_abort_merge", .{});
        try f.step();
        try testing.expectEqualStrings("Abort the merge?", f.frame.git_writes.question);
        const done = f.frame.git_writes.done;
        try git_actions.answer(&f.frame, true);
        try wait(&f, done);
        try testing.expect(f.frame.git.merging == null);
        try testing.expectEqual(@as(usize, 0), f.frame.git.status.files.len);
        var buf: [16]u8 = undefined;
        try testing.expectEqualStrings("ours\n", try tmp.dir.readFile(io, "a.txt", &buf));
    }

    // resolved, and committed with no message written: git's, without its comments
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "both\n" });
    try run(&f, "git_stage_all", "");
    try run(&f, "git_commit", "");
    try testing.expectEqualStrings("Committing the merge: done", f.frame.status);
    try testing.expect(f.frame.git.merging == null);
    try testing.expectEqualStrings("Merge branch 'topic'\n\n", try git_repo.output(io, arena.allocator(), root, &.{ "log", "-1", "--format=%B" }));
}
