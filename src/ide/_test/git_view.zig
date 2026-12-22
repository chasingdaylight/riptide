//! Tests: the Git view on a repository the test makes in a temporary
//! folder: the branch and the changed files, read again by Refresh Git
//! Status, and Return on a file opening it.

const std = @import("std");
const frame_test = @import("frame.zig");
const git_repo = @import("../../project/_test/git_repo.zig");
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

test "ide git view: the branch and the changed files, read again, and one opened" {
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

    // the branch's row, the group's, then the file's
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(git_view.name, tab.view);
    const st = try f.frame.panel_frame.states.get(git_view.TabState, tab.id);
    st.cursor[1] = 3;
    try f.step();
    try f.key(.@"return", 0);
    try f.step();
    try f.step();
    const shown = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, shown.expr, "a.zig"));
}
