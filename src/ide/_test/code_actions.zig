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

    // the fix for the line's problem first; a disabled action is left out
    try doc.buf.setSelections(&.{text.Selection.at(2)}, 0);
    try f.frame.queue.push("code_actions", .{ .tab = tab.id });
    try f.step();
    try waitFor(&f, listed);
    try testing.expectEqual(@as(usize, 3), f.frame.assist.actions.items.len);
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

fn onSecondLine(f: *Fixture) bool {
    const s = f.frame.servers.get(.zig) orelse return false;
    for (s.diagnostics.items) |fd| for (fd.list) |d| if (d.range.start.line == 1) return true;
    return false;
}

fn commandAnswered(f: *Fixture) bool {
    return f.frame.assist.actions.command == null;
}

/// Chooses the action at row `row`, from 1, of the list for the selection at `at`.
fn choose(f: *Fixture, doc: anytype, tab: anytype, at: u64, row: i64) !void {
    try doc.buf.setSelections(&.{text.Selection.at(at)}, 0);
    try f.frame.queue.push("code_actions", .{ .tab = tab.id });
    try f.step();
    try waitFor(f, listed);
    f.frame.assist.actions.list.cursor[1] = row;
    try f.h.push(.{ .kind = .text, .string = "\n" });
    try f.step();
    try f.step();
}

test "ide code actions: a command the server runs, its edits asked of the client" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const path = try fake_project.open(&f, a, &tmp, "a.zig", "const bad = 1;\n");
    try waitFor(&f, published);
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;

    // the fix, and the two commands, listed; the disabled action left out
    try doc.buf.setSelections(&.{text.Selection.at(8)}, 0);
    try f.frame.queue.push("code_actions", .{ .tab = tab.id });
    try f.step();
    try waitFor(&f, listed);
    try testing.expectEqual(@as(usize, 3), f.frame.assist.actions.items.len);
    try testing.expectEqualStrings("Explain", f.frame.assist.actions.items[1].title);

    // the server's edit made as it asks, then its command answered
    f.frame.assist.actions.list.cursor[1] = 2;
    try f.h.push(.{ .kind = .text, .string = "\n" });
    try f.step();
    try f.step();
    try testing.expect(f.frame.assist.actions.command != null);
    try waitFor(&f, commandAnswered);
    try testing.expectEqualStrings("// explained\nconst bad = 1;\n", try textOf(a, &f, path));

    // edits that cannot be read are not made, and the command fails
    try waitFor(&f, onSecondLine);
    try choose(&f, doc, tab, 21, 3);
    try waitFor(&f, commandAnswered);
    try testing.expectEqualStrings("// explained\nconst bad = 1;\n", try textOf(a, &f, path));
    try testing.expectEqualStrings("The language server could not run the code action", f.frame.status);
}
