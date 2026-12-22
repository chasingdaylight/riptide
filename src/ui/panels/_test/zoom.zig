//! Tests: zooming a panel, without a window: the commands, the focus kept
//! within the zoomed panel, splits and closes, and the layout's text.

// cspell:ignore unzoom unzooms -- the reference's command name

const std = @import("std");
const commands = @import("../commands.zig");
const config = @import("../config.zig");
const Panel = @import("../Panel.zig");
const Tree = @import("../Tree.zig");

const testing = std.testing;

/// Three panels side by side, the middle one split down.
fn layout(tree: *Tree) !struct { left: *Panel, top: *Panel, bottom: *Panel, right: *Panel } {
    const left = tree.root;
    const top = try tree.split(left, .right);
    const right = try tree.split(top, .right);
    const bottom = try tree.split(top, .down);
    tree.focusPanel(top);
    return .{ .left = left, .top = top, .bottom = bottom, .right = right };
}

fn run(tree: *Tree, name: []const u8, panel: *const Panel) !void {
    try testing.expect(try commands.run(tree, .{ .name = name, .regs = .{ .panel = panel.id } }));
}

test "zoom: zoom, unzoom and toggle" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const p = try layout(&tree);
    try run(&tree, "toggle_zoom_panel", p.top);
    try testing.expectEqual(p.top, tree.zoom_root);
    try run(&tree, "toggle_zoom_panel", p.top);
    try testing.expectEqual(null, tree.zoom_root);
    try run(&tree, "zoom_panel", p.left);
    try run(&tree, "zoom_panel", p.right);
    try testing.expectEqual(p.right, tree.zoom_root);
    try run(&tree, "unzoom_panel", p.right);
    try testing.expectEqual(null, tree.zoom_root);
    // with nothing zoomed, unzoom does nothing
    try run(&tree, "unzoom_panel", p.right);
    try testing.expectEqual(null, tree.zoom_root);
}

test "zoom: the focus moves within the zoomed panel" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const p = try layout(&tree);
    tree.zoom_root = p.top.parent;
    tree.cyclePanel(.next);
    try testing.expectEqual(p.bottom, tree.focused);
    tree.cyclePanel(.next);
    try testing.expectEqual(p.top, tree.focused);
    try testing.expectEqual(null, tree.panelToward(.right));
    try testing.expectEqual(p.bottom, tree.panelToward(.down));
    tree.zoom_root = null;
    try testing.expectEqual(p.right, tree.panelToward(.right));
}

test "zoom: a zoomed panel split across keeps the zoom on its new parent; closed, the zoom goes" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const p = try layout(&tree);
    tree.zoom_root = p.right;
    const below = try tree.split(p.right, .down);
    try testing.expectEqual(below.parent, tree.zoom_root);
    tree.closePanel(below);
    // the parent is gone and the right panel back in its place: no zoom
    try testing.expectEqual(null, tree.zoom_root);
    tree.zoom_root = p.left;
    tree.closePanel(p.left);
    try testing.expectEqual(null, tree.zoom_root);
}

test "zoom: the zoomed panel is kept in the layout's text" {
    var tree: Tree = try .init(testing.allocator, .x);
    defer tree.deinit();
    const p = try layout(&tree);
    tree.zoom_root = p.bottom;
    const text = try config.write(testing.allocator, &tree);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.find(u8, text, "zoom_root") != null);
    var back = try config.read(testing.allocator, text);
    defer back.deinit();
    const z = back.zoom_root orelse return error.TestUnexpectedResult;
    const parent = z.parent orelse return error.TestUnexpectedResult;
    try testing.expectEqual(parent.last, z);
    const again = try config.write(testing.allocator, &back);
    defer testing.allocator.free(again);
    try testing.expectEqualStrings(text, again);
}
