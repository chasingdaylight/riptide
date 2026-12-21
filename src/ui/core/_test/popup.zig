//! Tests: tooltips at the mouse and within the window, and a context menu
//! opened at its anchor, covering what is under it, and closed by escape
//! or a click outside it.

const std = @import("std");
const core = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const expectRect = harness.expectRect;
const flag = core.box_flag;
const Harness = harness.Harness;
const Key = core.Key;
const Signal = core.Signal;
const State = core.State;

/// A tooltip of one label, without a font: 10 of text padding wide and two
/// ems (48) tall, in a column and row with em (24) spacers around it.
fn tooltipFrame(h: *Harness) !*core.Box {
    const ui = try h.begin();
    try ui.tooltipBegin();
    _ = try ui.buildBoxFromString(flag.draw_text, "tip");
    try ui.tooltipEnd();
    const tip = ui.tooltip_root orelse return error.TestUnexpectedResult;
    try h.end();
    return tip;
}

fn findString(root: *core.Box, string: []const u8) ?*core.Box {
    var it: ?*core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (std.mem.eql(u8, b.string, string)) return b;
    }
    return null;
}

test "core: a tooltip opens at the mouse, within the window" {
    var h: Harness = .init(null);
    defer h.deinit();

    try h.moveMouse(100, 100);
    var tip = try tooltipFrame(&h);
    try expectRect(.{ 115, 115, 173, 211 }, tip);
    const column = tip.first orelse return error.TestUnexpectedResult;
    try expectRect(.{ 115, 115, 173, 211 }, column);
    try testing.expectEqual(@as(f32, 0.5), h.state.tooltip_open_t);

    // near the corner it is moved back in, its contents with it
    try h.moveMouse(380, 280);
    tip = try tooltipFrame(&h);
    try expectRect(.{ 342, 204, 400, 300 }, tip);
    const label = findString(tip, "tip") orelse return error.TestUnexpectedResult;
    try expectRect(.{ 366, 228, 376, 276 }, label);

    // a frame without it: closing
    _ = try h.begin();
    try h.end();
    try testing.expectEqual(@as(f32, 0.375), h.state.tooltip_open_t);
}

const menu_key: Key = .fromString(.zero, "menu");

const MenuFrame = struct {
    button: Signal,
    under: Signal,
    item: ?Signal,
};

/// A button at x 0 to 100 that opens the menu at (120, 30) when `open`, a box
/// at x 100 to 200 that the menu covers, and the menu: an 80 by 20 item
/// between em spacers. The spacers are as wide as the bottom of the width
/// stack, which is the children sum the build pushes first: 0.
fn menuFrame(h: *Harness, open: bool) !MenuFrame {
    const ui = try h.begin();
    _ = try ui.setNext(.pref_width, .px(100, 1));
    _ = try ui.setNext(.pref_height, .px(30, 1));
    const button = ui.signalFromBox(try ui.buildBoxFromString(flag.clickable, "button"));
    if (open) ui.ctxMenuOpen(menu_key, button.box.key, .{ .x = 120, .y = 30 });
    _ = try ui.setNext(.pref_width, .px(100, 1));
    _ = try ui.setNext(.pref_height, .px(80, 1));
    const under = ui.signalFromBox(try ui.buildBoxFromString(flag.clickable, "under"));

    var item: ?Signal = null;
    if (try ui.beginCtxMenu(menu_key)) {
        _ = try ui.setNext(.pref_width, .px(80, 1));
        _ = try ui.setNext(.pref_height, .px(20, 1));
        item = ui.signalFromBox(try ui.buildBoxFromString(flag.clickable, "item"));
    }
    try ui.endCtxMenu();
    try h.end();
    return .{ .button = button, .under = under, .item = item };
}

fn click(h: *Harness, x: f32, y: f32) !void {
    try h.moveMouse(x, y);
    try h.press(.left);
    try h.release(.left);
}

test "core: a context menu opens at its anchor and covers what is under it" {
    var h: Harness = .init(null);
    defer h.deinit();
    _ = try menuFrame(&h, false);
    var f = try menuFrame(&h, true);
    try testing.expect(f.item == null and !h.state.anyCtxMenuIsOpen());

    f = try menuFrame(&h, false);
    try testing.expect(h.state.ctxMenuIsOpen(menu_key));
    const menu = h.state.ctx_menu_root orelse return error.TestUnexpectedResult;
    try expectRect(.{ 120, 30, 200, 98 }, menu);
    const item = f.item orelse return error.TestUnexpectedResult;
    try expectRect(.{ 120, 54, 200, 74 }, item.box);

    // a click on the menu, beside the item, goes to neither the box under
    // it nor the item, and leaves the menu open
    try click(&h, 160, 40);
    f = try menuFrame(&h, false);
    try testing.expect(!f.under.pressed() and !f.under.mouseOver());
    try testing.expect(!(f.item orelse return error.TestUnexpectedResult).pressed());
    f = try menuFrame(&h, false);
    try testing.expect(h.state.ctxMenuIsOpen(menu_key));

    // the item takes a click on it
    try click(&h, 160, 64);
    f = try menuFrame(&h, false);
    try testing.expect((f.item orelse return error.TestUnexpectedResult).clicked());
    f = try menuFrame(&h, false);
    try testing.expect(h.state.ctxMenuIsOpen(menu_key));

    // escape closes it
    try h.push(.{ .kind = .press, .slot = .cancel, .key = .esc });
    _ = try menuFrame(&h, false);
    f = try menuFrame(&h, false);
    try testing.expect(f.item == null and !h.state.anyCtxMenuIsOpen());
}

test "core: a click outside a context menu closes it" {
    var h: Harness = .init(null);
    defer h.deinit();
    _ = try menuFrame(&h, false);
    _ = try menuFrame(&h, true);
    _ = try menuFrame(&h, false);
    try testing.expect(h.state.ctxMenuIsOpen(menu_key));

    // on nothing
    try click(&h, 300, 200);
    _ = try menuFrame(&h, false);
    var f = try menuFrame(&h, false);
    try testing.expect(f.item == null and !h.state.anyCtxMenuIsOpen());

    // on a box: the box takes the click, and the menu closes
    _ = try menuFrame(&h, true);
    _ = try menuFrame(&h, false);
    try testing.expect(h.state.ctxMenuIsOpen(menu_key));
    try click(&h, 50, 15);
    f = try menuFrame(&h, false);
    try testing.expect(f.button.clicked());
    f = try menuFrame(&h, false);
    try testing.expect(f.item == null and !h.state.anyCtxMenuIsOpen());
}
