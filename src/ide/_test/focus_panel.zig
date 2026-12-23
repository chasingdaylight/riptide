//! Tests: Ctrl+Alt with Left and Right, and the directional focus commands,
//! focus the panel that way in the default layout, and none past the
//! window's edge; Ctrl+Alt with Up and Down add cursors instead (#308).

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

fn run(f: *Fixture, name: []const u8, expected: []const u8) !void {
    try f.frame.queue.push(name, .{});
    try f.step();
    try testing.expectEqualStrings(expected, focusedView(f));
}

test "ide: the directional focus commands focus the panel that way in the default layout" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try testing.expectEqualStrings("code", focusedView(&f));
    // the code panel's middle right is beside the properties
    try go(&f, .right, "properties");
    try go(&f, .right, "properties");
    try run(&f, "focus_panel_up", "files");
    try run(&f, "focus_panel_up", "files");
    try run(&f, "focus_panel_down", "properties");
    try run(&f, "focus_panel_down", "symbols");
    try run(&f, "focus_panel_down", "symbols");
    try go(&f, .left, "code");
    try go(&f, .left, "code");
    try run(&f, "focus_panel_up", "code");
    try run(&f, "focus_panel_down", "code");
}

test "ide: Ctrl+Alt+Up and Down leave the focus where it is" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try go(&f, .right, "properties");
    try go(&f, .up, "properties");
    try go(&f, .down, "properties");
}
