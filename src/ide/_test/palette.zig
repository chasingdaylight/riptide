//! Tests: the palette and the lister of views in the window frame of
//! `riptide ui`: opened by their bindings and the add button, filtered by
//! typing, run by the keys and the mouse, and its binding buttons.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const Binding = @import("../../ui/commands/Binding.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

/// A window large enough for the palette's rows.
fn initLarge(f: *Fixture) !void {
    try f.init();
    f.h.size = .{ .x = 1200, .y = 900 };
}

fn opened(f: *Fixture) !void {
    try initLarge(f);
    for (0..3) |_| try f.step();
    try f.key(.p, m.ctrl | m.shift);
    try testing.expect(f.frame.lister.open);
    try testing.expect(f.frame.lister.big_rows);
}

test "ide palette: Ctrl+Shift+P and F1 open it, Escape closes it" {
    var f: Fixture = undefined;
    try opened(&f);
    defer f.deinit();
    _ = try f.center("###row_accept");
    try f.key(.esc, 0);
    try testing.expect(!f.frame.lister.open);
    try f.key(.f1, 0);
    try testing.expect(f.frame.lister.open);
}

test "ide palette: typing filters it and is not taken by bindings" {
    var f: Fixture = undefined;
    try opened(&f);
    defer f.deinit();
    try f.typeText("split");
    try testing.expectEqualStrings("split", f.frame.lister.needle());
    try testing.expect(f.center("###row_new_panel_right") catch null != null);
    try testing.expect(f.center("###row_exit") catch null == null);
}

test "ide palette: Return runs the first row, the arrows move the selection" {
    var f: Fixture = undefined;
    try opened(&f);
    defer f.deinit();
    const before = f.frame.tree.focused;
    try f.typeText("split panel right");
    try f.key(.@"return", 0);
    try testing.expect(!f.frame.lister.open);
    try testing.expectEqual(before.next, f.frame.tree.focused);

    try f.key(.p, m.ctrl | m.shift);
    try f.typeText("window font size");
    try f.key(.down, 0);
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try testing.expectEqual(@as(f32, 10), f.frame.font_size);
}

test "ide palette: a click on a row runs it, a press outside closes it" {
    var f: Fixture = undefined;
    try opened(&f);
    defer f.deinit();
    try f.typeText("increase");
    for (0..6) |_| try f.step();
    try f.click(.left, "###row_inc_window_font_size");
    try testing.expectEqual(@as(f32, 12), f.frame.font_size);
    try f.key(.p, m.ctrl | m.shift);
    for (0..6) |_| try f.step();
    try f.h.moveMouse(2, 290);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expect(!f.frame.lister.open);
}

test "ide palette: the add button lists the views and opens the one chosen in its panel" {
    var f: Fixture = undefined;
    try initLarge(&f);
    defer f.deinit();
    for (0..3) |_| try f.step();
    const panel = f.frame.tree.root.first orelse return error.TestUnexpectedResult;
    var buf: [64]u8 = undefined;
    try f.click(.left, try std.fmt.bufPrint(&buf, "+##add_new_tab_button_{d}", .{panel.id}));
    try testing.expect(f.frame.lister.open);
    try testing.expect(!f.frame.lister.big_rows);
    try testing.expect(f.center("###row_exit") catch null == null);
    const tabs = panel.tabs.items.len;
    for (0..6) |_| try f.step();
    try f.click(.left, "###row_watch");
    try testing.expectEqual(tabs + 1, panel.tabs.items.len);
    try testing.expectEqualStrings("watch", (panel.selected_tab orelse return error.TestUnexpectedResult).view);
}

test "ide palette: the add button pressed again closes the lister it opened, and another opens it" {
    var f: Fixture = undefined;
    try initLarge(&f);
    defer f.deinit();
    for (0..3) |_| try f.step();
    const panel = f.frame.tree.root.first orelse return error.TestUnexpectedResult;
    const other = (panel.next orelse return error.TestUnexpectedResult).firstLeaf();
    var buf: [64]u8 = undefined;
    const button = try std.fmt.bufPrint(&buf, "+##add_new_tab_button_{d}", .{panel.id});
    try f.click(.left, button);
    try testing.expect(f.frame.lister.open);
    for (0..6) |_| try f.step();
    try f.click(.left, button);
    for (0..2) |_| try f.step();
    try testing.expect(!f.frame.lister.open);
    // and again it opens
    try f.click(.left, button);
    try testing.expect(f.frame.lister.open);
    for (0..6) |_| try f.step();
    // the button of another panel closes it and opens it for that panel
    var other_buf: [64]u8 = undefined;
    const other_button = try std.fmt.bufPrint(&other_buf, "+##add_new_tab_button_{d}", .{other.id});
    try f.click(.left, other_button);
    for (0..2) |_| try f.step();
    try testing.expect(f.frame.lister.open);
}

test "ide palette: a binding button takes the next key as the binding" {
    var f: Fixture = undefined;
    try opened(&f);
    defer f.deinit();
    try f.typeText("exit");
    for (0..6) |_| try f.step();
    // the add button of Exit's row, which may not be the only row
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const row = harness.findKey(root, "###row_exit") orelse return error.TestUnexpectedResult;
    const add = (harness.findKey(row, "###add_binding") orelse return error.TestUnexpectedResult).rect.center();
    try f.h.moveMouse(add.x, add.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expect(f.frame.rebind.isFor("exit", null));
    try f.key(.q, m.ctrl);
    try testing.expect(!f.frame.rebind.active);
    try testing.expect(f.frame.lister.open);
    const want: Binding = .{ .key = .q, .modifiers = m.ctrl };
    var found = false;
    for (f.frame.key_map.entries.items) |e| {
        if (std.mem.eql(u8, e.name, "exit") and e.binding.eql(want)) found = true;
    }
    try testing.expect(found);
}
