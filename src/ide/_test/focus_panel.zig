//! Tests: Ctrl+Alt with the arrows focuses the panel that way in the
//! default layout, and none past the window's edge.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

/// The view of the focused panel's selected tab; the code panel has none.
fn focusedView(f: *Fixture) []const u8 {
    const tab = f.frame.tree.focused.selected_tab orelse return "code";
    return tab.view;
}

fn go(f: *Fixture, k: core.wm.Key, expected: []const u8) !void {
    try f.key(k, m.ctrl | m.alt);
    try testing.expectEqualStrings(expected, focusedView(f));
}

test "ide: Ctrl+Alt and the arrows focus the panel that way in the default layout" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try testing.expectEqualStrings("code", focusedView(&f));
    // the code panel's middle right is beside the properties
    try go(&f, .right, "properties");
    try go(&f, .right, "properties");
    try go(&f, .up, "files");
    try go(&f, .up, "files");
    try go(&f, .down, "properties");
    try go(&f, .down, "symbols");
    try go(&f, .down, "symbols");
    try go(&f, .left, "code");
    try go(&f, .left, "code");
    try go(&f, .up, "code");
    try go(&f, .down, "code");
}

test "ide: the directional focus commands run from the queue, as the palette and menus run them" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try f.frame.queue.push("focus_panel_right", .{});
    try f.step();
    try testing.expectEqualStrings("properties", focusedView(&f));
    try f.frame.queue.push("focus_panel_up", .{});
    try f.step();
    try testing.expectEqualStrings("files", focusedView(&f));
}
