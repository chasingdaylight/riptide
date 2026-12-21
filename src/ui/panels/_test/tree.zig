//! Tests: the panel tree's commands and rectangles, without a window.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const Panel = @import("../Panel.zig");
const Tree = @import("../Tree.zig");

const testing = std.testing;
const Bounds = core.Bounds;

const square: Bounds = .{ .max = .{ .x = 1000, .y = 1000 } };

fn expectRect(expected: [4]f32, tree: *const Tree, panel: *const Panel) !void {
    const r = Panel.targetRect(square, tree.root, panel);
    try testing.expectEqual(expected, [4]f32{ r.min.x, r.min.y, r.max.x, r.max.y });
}

fn expectViews(expected: []const []const u8, panel: *const Panel) !void {
    try testing.expectEqual(expected.len, panel.tabs.items.len);
    for (expected, panel.tabs.items) |e, t| try testing.expectEqualStrings(e, t.view);
}

/// The reference's default layout: a left column of 70 percent, and a
/// right one split in quarter, half and quarter.
fn defaultLayout(tree: *Tree) !struct { left: *Panel, top: *Panel, middle: *Panel, bottom: *Panel } {
    const left = tree.root;
    _ = try tree.openTab(left, "getting_started");
    const right = try tree.split(left, .right);
    left.pct_of_parent = 0.7;
    right.pct_of_parent = 0.3;
    _ = try tree.openTab(right, "targets");
    const middle = try tree.split(right, .down);
    _ = try tree.openTab(middle, "watch");
    _ = try tree.openTab(middle, "output");
    const bottom = try tree.split(middle, .down);
    _ = try tree.openTab(bottom, "call_stack");
    right.pct_of_parent = 0.25;
    middle.pct_of_parent = 0.5;
    bottom.pct_of_parent = 0.25;
    tree.focusPanel(left);
    return .{ .left = left, .top = right, .middle = middle, .bottom = bottom };
}

test "panels: a split across the parent's axis makes a parent; along it, a sibling" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const a = tree.root;
    const b = try tree.split(a, .right);
    try testing.expect(tree.root != a);
    try testing.expectEqual(core.Axis2.x, tree.root.split_axis);
    try testing.expectEqual(core.Axis2.y, a.split_axis);
    try testing.expectEqual(b, tree.focused);
    try expectRect(.{ 0, 0, 500, 1000 }, &tree, a);
    try expectRect(.{ 500, 0, 1000, 1000 }, &tree, b);

    // along the root's axis: a third sibling, each a third
    const c = try tree.split(a, .right);
    try testing.expectEqual(@as(u64, 3), tree.root.child_count);
    try testing.expectEqual(c, a.next);
    try expectRect(.{ 0, 0, 333, 1000 }, &tree, a);
    try expectRect(.{ 333, 0, 667, 1000 }, &tree, c);
    try expectRect(.{ 667, 0, 1000, 1000 }, &tree, b);

    // across: `c` and a new panel above it share its place
    const d = try tree.split(c, .up);
    try testing.expectEqual(d, c.prev);
    try testing.expectEqual(core.Axis2.y, (d.parent orelse return error.TestUnexpectedResult).split_axis);
    try expectRect(.{ 333, 0, 667, 500 }, &tree, d);
    try expectRect(.{ 333, 500, 667, 1000 }, &tree, c);
}

test "panels: the default layout's rectangles" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    try expectRect(.{ 0, 0, 700, 1000 }, &tree, l.left);
    try expectRect(.{ 700, 0, 1000, 250 }, &tree, l.top);
    try expectRect(.{ 700, 250, 1000, 750 }, &tree, l.middle);
    try expectRect(.{ 700, 750, 1000, 1000 }, &tree, l.bottom);
    var leaves: usize = 0;
    var it: ?*Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) leaves += @intFromBool(p.isLeaf());
    try testing.expectEqual(@as(usize, 4), leaves);
}

test "panels: closing one of three gives its share to the rest" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    tree.focusPanel(l.middle);
    tree.closePanel(l.middle);
    try testing.expectEqual(l.top, tree.focused);
    try expectRect(.{ 700, 0, 1000, 500 }, &tree, l.top);
    try expectRect(.{ 700, 500, 1000, 1000 }, &tree, l.bottom);
}

test "panels: closing one of two puts the other in the parent's place" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    tree.closePanel(l.left);
    // the right column is the root now, split down
    try testing.expectEqual(core.Axis2.y, tree.root.split_axis);
    try testing.expectEqual(l.top, tree.root.first);
    try testing.expectEqual(l.top, tree.focused);
    try expectRect(.{ 0, 0, 1000, 250 }, &tree, l.top);
    try expectRect(.{ 0, 750, 1000, 1000 }, &tree, l.bottom);
}

test "panels: a kept child's children along the grandparent's axis join it" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const a = tree.root;
    const b = try tree.split(a, .right);
    const c = try tree.split(b, .down);
    const d = try tree.split(c, .right);
    // the root holds a and (b above (c beside d)); closing b leaves c and d
    // in the root's row, sharing the right half
    tree.closePanel(b);
    try testing.expectEqual(@as(u64, 3), tree.root.child_count);
    try testing.expectEqual(c, a.next);
    try testing.expectEqual(d, c.next);
    try testing.expectEqual(core.Axis2.y, c.split_axis);
    try expectRect(.{ 0, 0, 500, 1000 }, &tree, a);
    try expectRect(.{ 500, 0, 750, 1000 }, &tree, c);
    try expectRect(.{ 750, 0, 1000, 1000 }, &tree, d);
}

test "panels: the root is never closed" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    tree.closePanel(tree.root);
    try testing.expect(tree.root.isLeaf());
}

test "panels: a tab moved out of its panel's last place closes the panel" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    const targets = l.top.tabs.items[0];
    const output = l.middle.tabs.items[1];
    try tree.moveTab(targets, l.middle, l.middle.tabs.items[0]);
    try expectViews(&.{ "watch", "targets", "output" }, l.middle);
    try testing.expectEqual(targets, l.middle.selected_tab);
    try testing.expectEqual(l.middle, tree.focused);
    try testing.expectEqual(@as(u64, 2), (tree.root.last orelse return error.TestUnexpectedResult).child_count);
    try expectRect(.{ 700, 0, 1000, 667 }, &tree, l.middle);

    // moved within its panel, to the front
    try tree.moveTab(output, l.middle, null);
    try expectViews(&.{ "output", "watch", "targets" }, l.middle);
    // after itself: nothing moves
    try tree.moveTab(output, l.middle, output);
    try expectViews(&.{ "output", "watch", "targets" }, l.middle);
}

test "panels: a tab left in its panel makes the panel select its first" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    const output = l.middle.tabs.items[1];
    try tree.moveTab(output, l.left, null);
    try testing.expectEqual(l.middle.tabs.items[0], l.middle.selected_tab);
    try expectViews(&.{ "output", "getting_started" }, l.left);
}

test "panels: a tab dropped on a split moves into the new panel" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    const call_stack = l.bottom.tabs.items[0];
    try tree.splitWithTab(l.left, .down, l.bottom, call_stack);
    const new = tree.focused;
    try expectViews(&.{"call_stack"}, new);
    try testing.expectEqual(call_stack, new.selected_tab);
    // the bottom panel was left empty and closed
    try testing.expect(!tree.contains(l.bottom));
    try expectRect(.{ 0, 500, 700, 1000 }, &tree, new);
    try expectRect(.{ 700, 333, 1000, 1000 }, &tree, l.middle);

    // its panel's last tab onto its own split: the panel stays, empty
    const getting_started = l.left.tabs.items[0];
    try tree.splitWithTab(l.left, .right, l.left, getting_started);
    try testing.expect(tree.contains(l.left));
    try expectViews(&.{}, l.left);
}

test "panels: closing the selected tab selects the next, or else the one before" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const p = tree.root;
    const a = try tree.openTab(p, "a");
    const b = try tree.openTab(p, "b");
    const c = try tree.openTab(p, "c");
    tree.focusTab(p, b);
    tree.closeTab(b);
    try testing.expectEqual(c, p.selected_tab);
    tree.closeTab(c);
    try testing.expectEqual(a, p.selected_tab);
    tree.closeTab(a);
    try testing.expectEqual(@as(?*Panel.Tab, null), p.selected_tab);
    try testing.expect(tree.contains(p));
}

test "panels: tabs move right and left around the ends" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const p = tree.root;
    const a = try tree.openTab(p, "a");
    _ = try tree.openTab(p, "b");
    const c = try tree.openTab(p, "c");
    try tree.shiftTab(a, .max);
    try expectViews(&.{ "b", "a", "c" }, p);
    try tree.shiftTab(c, .max);
    try expectViews(&.{ "c", "b", "a" }, p);
    try tree.shiftTab(c, .min);
    try expectViews(&.{ "b", "a", "c" }, p);
    try tree.shiftTab(a, .min);
    try expectViews(&.{ "a", "b", "c" }, p);
}

test "panels: the next and previous tab and panel, around the ends" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    tree.cyclePanel(.next);
    try testing.expectEqual(l.top, tree.focused);
    tree.cyclePanel(.prev);
    try testing.expectEqual(l.left, tree.focused);
    tree.cyclePanel(.prev);
    try testing.expectEqual(l.bottom, tree.focused);
    tree.cyclePanel(.next);
    try testing.expectEqual(l.left, tree.focused);

    tree.focusPanel(l.middle);
    const watch = l.middle.tabs.items[0];
    tree.focusTab(l.middle, watch);
    tree.cycleTab(.next);
    try testing.expectEqualStrings("output", (l.middle.selected_tab orelse return error.TestUnexpectedResult).view);
    tree.cycleTab(.next);
    try testing.expectEqual(watch, l.middle.selected_tab);
    tree.cycleTab(.prev);
    try testing.expectEqualStrings("output", (l.middle.selected_tab orelse return error.TestUnexpectedResult).view);
}

test "panels: tabs on the bottom pass to a panel split beside" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    tree.setTabSide(tree.root, .max);
    const right = try tree.split(tree.root, .right);
    try testing.expectEqual(core.Side.max, right.tab_side);
    const below = try tree.split(right, .down);
    try testing.expectEqual(core.Side.min, below.tab_side);
}

test "panels: panels and tabs are found by ID" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const l = try defaultLayout(&tree);
    try testing.expectEqual(l.middle, (tree.panelFromId(l.middle.id) orelse return error.TestUnexpectedResult));
    const output = l.middle.tabs.items[1];
    try testing.expectEqual(output, (tree.tabFromId(output.id) orelse return error.TestUnexpectedResult));
    try testing.expectEqual(@as(?*Panel, null), tree.panelFromId(output.id));
}
