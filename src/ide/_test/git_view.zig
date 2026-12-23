//! Tests: the Git view on a repository the test makes in a temporary
//! folder: the branch and the changed files, read again by Refresh Git
//! Status, Return on a file opening its diff, and Return on a line of
//! the diff opening the file there; blame in a text tab's gutter.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
const git_blame = @import("../git_blame.zig");
const git_diff_view = @import("../git_diff_view.zig");
const git_view = @import("../git_view.zig");
const view_tabs = @import("../view_tabs.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

fn waitReads(f: *Fixture, n: u64) !void {
    for (0..1000) |_| {
        try f.step();
        if (f.frame.git.reads >= n) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

test "ide git view: the branch and the changed files, read again, a diff, and a line of it opened" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rel = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const root = try Io.Dir.cwd().realPathFileAlloc(io, rel, a);
    try git_repo.init(io, tmp.dir, root, &.{.{ "a.zig", "const a = 1;\n" }});
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 2;\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = rel });
    try f.step();
    _ = try view_tabs.show(&f.frame, git_view.name);
    try f.step();
    try waitReads(&f, 1);
    const g = &f.frame.git;
    try testing.expectEqualStrings("main", g.status.branch);
    try testing.expectEqual(@as(usize, 1), g.status.files.len);
    try testing.expectEqualStrings("a.zig", g.status.files[0].path);

    // a file made since shows once read again
    try tmp.dir.writeFile(io, .{ .sub_path = "c.zig", .data = "const c = 3;\n" });
    try f.frame.queue.push("refresh_git", .{});
    try waitReads(&f, 2);
    try testing.expectEqual(@as(usize, 2), g.status.files.len);
    try testing.expectEqual(@as(usize, 1), g.status.count(.untracked));

    // the branch's row, the buttons', the message's and the new branch's, the group's, then the file's
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(git_view.name, tab.view);
    const st = try f.frame.panel_frame.states.get(git_view.TabState, tab.id);
    st.cursor[1] = 3 + 3;
    try f.step();
    try f.key(.@"return", 0);
    const diff_tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(git_diff_view.name, diff_tab.view);
    try testing.expectEqualStrings("changed:a.zig", diff_tab.expr);
    for (0..1000) |_| {
        try f.step();
        if (f.frame.git_diffs.list.items.len != 0 and f.frame.git_diffs.list.items[0].reads != 0) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    const lines = f.frame.git_diffs.list.items[0].lines;
    // the header's four lines, the hunk's, the removed line and the added one
    try testing.expectEqual(@as(usize, 7), lines.len);
    try testing.expectEqualStrings("const a = 2;", lines[6].text);

    const dst = try f.frame.panel_frame.states.get(git_diff_view.TabState, diff_tab.id);
    dst.cursor[1] = 7;
    try f.step();
    try f.key(.@"return", 0);
    try f.step();
    const shown = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, shown.expr, "a.zig"));
    try testing.expectEqualStrings("text", shown.view);
}

fn waitBlame(f: *Fixture, path: []const u8, n: u64) !void {
    for (0..1000) |_| {
        try f.step();
        if (f.frame.git_blames.reads(path) >= n) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

test "ide git blame: each line's commit in the gutter, and none for a line not committed" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rel = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const root = try Io.Dir.cwd().realPathFileAlloc(io, rel, a);
    try git_repo.init(io, tmp.dir, root, &.{.{ "a.zig", "const a = 1;\nconst b = 2;\n" }});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = rel });
    try f.step();
    const path = try Io.Dir.path.join(a, &.{ root, "a.zig" });
    try f.frame.queue.push("open", .{ .string = path });
    try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push("toggle_blame", .{ .tab = tab.id });
    try f.step();
    try testing.expect(git_blame.shown(tab));
    const doc = f.frame.documents.find(tab.expr) orelse return error.TestUnexpectedResult;
    try waitBlame(&f, doc.path, 1);
    const notes = f.frame.git_blames.list.items[0].notes;
    try testing.expectEqual(@as(usize, 2), notes.len);
    try testing.expect(std.mem.find(u8, notes[0].text, "Test") != null);

    // a line typed since has none, and the others keep theirs
    try doc.buf.replace(.{ .min = 0, .max = 0 }, "// new\n");
    try waitBlame(&f, doc.path, 2);
    const after = f.frame.git_blames.list.items[0].notes;
    try testing.expectEqual(@as(usize, 3), after.len);
    try testing.expectEqualStrings("", after[0].text);
    try testing.expect(after[1].text.len != 0);

    // turned off, the blame is let go
    try f.frame.queue.push("toggle_blame", .{ .tab = tab.id });
    try f.step();
    try f.step();
    try f.step();
    try testing.expect(!git_blame.shown(tab));
    try testing.expectEqual(@as(usize, 0), f.frame.git_blames.list.items.len);
}
