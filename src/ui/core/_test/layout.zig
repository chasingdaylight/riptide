//! Tests: layout of a small tree, checked against rectangles worked out by
//! hand.

const std = @import("std");
const core = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const expectRect = harness.expectRect;
const flag = core.box_flag;
const Harness = harness.Harness;
const Size = core.Size;
const State = core.State;

fn sized(ui: *State, name: []const u8, w: Size, ht: Size) !*core.Box {
    _ = try ui.setNext(.pref_width, w);
    _ = try ui.setNext(.pref_height, ht);
    return ui.buildBoxFromString(0, name);
}

fn parent(ui: *State, name: []const u8, axis: core.Axis2, w: Size, ht: Size, flags: core.BoxFlags) !*core.Box {
    _ = try ui.setNext(.pref_width, w);
    _ = try ui.setNext(.pref_height, ht);
    _ = try ui.setNext(.child_layout_axis, axis);
    const box = try ui.buildBoxFromString(flags, name);
    _ = try ui.push(.parent, box);
    return box;
}

test "core: layout of pixel, text, percent and children-sum sizes, with overflow and a floating box" {
    var h: Harness = .init(null);
    defer h.deinit();
    const ui = try h.begin();

    // a column 200 wide, as tall as its children
    const col = try parent(ui, "col", .y, .px(200, 1), .childrenSum(1), 0);
    const a = try sized(ui, "a", .pct(1, 1), .px(20, 1));
    // the column's height is not known: half the window's 300
    const b = try sized(ui, "b", .px(50, 1), .pct(0.5, 1));
    // no font: the text is 0 wide, then 10 of padding and 3 on each side
    _ = try ui.setNext(.text_padding, 3);
    const t = try sized(ui, "t", .textDim(10, 1), .px(18, 1));
    // floating: where it is put, and not counted in the column's height
    _ = try ui.setNext(.fixed_x, 5);
    _ = try ui.setNext(.fixed_y, 7);
    const f = try sized(ui, "f", .px(10, 1), .px(10, 1));
    _ = ui.pop(.parent);

    // a row as wide as its children
    const row = try parent(ui, "row", .x, .childrenSum(1), .px(40, 1), 0);
    const d = try sized(ui, "d", .px(30, 1), .px(40, 1));
    const e = try sized(ui, "e", .px(70, 1), .pct(0.5, 1));
    _ = ui.pop(.parent);

    // a column of two rows too narrow for their children
    const k = try parent(ui, "k", .y, .px(100, 1), .childrenSum(1), 0);
    const o = try parent(ui, "o", .x, .px(100, 1), .px(20, 1), 0);
    // 60 too wide: each gives its loose part (40 and 80) times 60/120
    const o1 = try sized(ui, "o1", .px(80, 0.5), .px(30, 1));
    const o2 = try sized(ui, "o2", .px(80, 0), .px(30, 1));
    _ = ui.pop(.parent);
    // this one lets them overflow
    const v = try parent(ui, "v", .x, .px(100, 1), .px(20, 1), flag.allow_overflow_x);
    const v1 = try sized(ui, "v1", .px(80, 0.5), .px(10, 1));
    const v2 = try sized(ui, "v2", .px(80, 0), .pct(1, 1));
    _ = ui.pop(.parent);
    _ = ui.pop(.parent);
    try h.end();

    try expectRect(.{ 0, 0, 200, 188 }, col);
    try expectRect(.{ 0, 0, 200, 20 }, a);
    try expectRect(.{ 0, 20, 50, 170 }, b);
    try expectRect(.{ 0, 170, 16, 188 }, t);
    try expectRect(.{ 5, 7, 15, 17 }, f);

    try expectRect(.{ 200, 0, 300, 40 }, row);
    try expectRect(.{ 200, 0, 230, 40 }, d);
    try expectRect(.{ 230, 0, 300, 20 }, e);

    try expectRect(.{ 300, 0, 400, 40 }, k);
    try expectRect(.{ 300, 0, 400, 20 }, o);
    // across the row, 30 tall children are cut to its 20
    try expectRect(.{ 300, 0, 360, 20 }, o1);
    try expectRect(.{ 360, 0, 400, 20 }, o2);
    try expectRect(.{ 300, 20, 400, 40 }, v);
    try expectRect(.{ 300, 20, 380, 30 }, v1);
    try expectRect(.{ 380, 20, 460, 40 }, v2);
    // what the children take, for scrolling
    try testing.expectEqual(@as(f32, 160), v.view_bounds.x);
}

test "core: a view offset moves the children, except those that skip it" {
    var h: Harness = .init(null);
    defer h.deinit();
    var ui = try h.begin();
    var pane = try parent(ui, "pane", .y, .px(100, 1), .px(100, 1), flag.view_scroll_y | flag.view_clamp_y | flag.mouse_clickable);
    _ = try sized(ui, "x", .px(100, 1), .px(150, 1));
    _ = ui.pop(.parent);
    try h.end();
    try testing.expectEqual(@as(f32, 150), pane.view_bounds.y);

    pane.view_off = .{ .x = 0, .y = 30 };
    pane.view_off_target = pane.view_off;
    ui = try h.begin();
    pane = try parent(ui, "pane", .y, .px(100, 1), .px(100, 1), flag.view_scroll_y | flag.view_clamp_y | flag.mouse_clickable);
    const x = try sized(ui, "x", .px(100, 1), .px(150, 1));
    _ = try ui.setNext(.flags, flag.skip_view_off_y);
    const pinned = try sized(ui, "pinned", .px(10, 1), .px(10, 1));
    _ = ui.pop(.parent);
    try h.end();
    try expectRect(.{ 0, -30, 100, 120 }, x);
    try expectRect(.{ 0, 150, 10, 160 }, pinned);
}
