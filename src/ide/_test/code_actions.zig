//! Tests: code actions from the fake language server `zig build test`
//! builds, listed at the cursor and the one chosen made.

const std = @import("std");
const fake_project = @import("fake_project.zig");
const frame_test = @import("frame.zig");
const text = @import("rstd").text;

const testing = std.testing;
const Fixture = frame_test.Fixture;
const textOf = fake_project.textOf;
const waitFor = fake_project.waitFor;

fn published(f: *Fixture) bool {
    const s = f.frame.servers.get(.zig) orelse return false;
    return s.diagnostics.items.len != 0;
}

fn listed(f: *Fixture) bool {
    return f.frame.assist.actions.open;
}

fn answered(f: *Fixture) bool {
    return f.frame.assist.actions.pending == null;
}

test "ide code actions: a problem's fix chosen from the list, and none where there is no problem" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const path = try fake_project.open(&f, a, &tmp, "a.zig", "const bad = 1;\nconst x = 2;\n");
    try waitFor(&f, published);
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;

    // the fix for the line's problem alone: a command or a disabled action is left out
    try doc.buf.setSelections(&.{text.Selection.at(2)}, 0);
    try f.frame.queue.push("code_actions", .{ .tab = tab.id });
    try f.step();
    try waitFor(&f, listed);
    try testing.expectEqual(@as(usize, 1), f.frame.assist.actions.items.len);
    try testing.expectEqualStrings("Change bad to good", f.frame.assist.actions.items[0].title);
    try f.h.push(.{ .kind = .press, .key = .@"return" });
    try f.h.push(.{ .kind = .text, .string = "\n" });
    try f.step();
    try f.step();
    try testing.expectEqualStrings("const good = 1;\nconst x = 2;\n", try textOf(a, &f, path));
    try testing.expect(!f.frame.assist.actions.open);

    // a line without a problem has nothing to make
    try doc.buf.setSelections(&.{text.Selection.at(20)}, 0);
    try f.frame.queue.push("code_actions", .{ .tab = tab.id });
    try f.step();
    try waitFor(&f, answered);
    try testing.expect(!f.frame.assist.actions.open);
    try testing.expectEqualStrings("No code actions here", f.frame.status);
}
