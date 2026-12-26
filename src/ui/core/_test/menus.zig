//! Tests: a menu higher than the window scrolls, by the wheel, its strips
//! and the keyboard, and a menu's row opens a submenu beside it.

const std = @import("std");
const core = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const flag = core.box_flag;
const Box = core.Box;
const Harness = harness.Harness;
const Key = core.Key;

const menu_key: Key = .fromString(.zero, "menu");
const sub_key: Key = .fromString(.zero, "sub");

/// A window 400 by 300, a button, and its menu of `rows` rows 100 by 30,
/// whose second opens a submenu of `sub_rows`, if any.
const Rig = struct {
    h: Harness,
    rows: usize,
    sub_rows: usize = 0,
    clicked: ?usize = null,
    sub_clicked: ?usize = null,

    fn init(rows: usize, sub_rows: usize) !Rig {
        var r: Rig = .{ .h = .init(null), .rows = rows, .sub_rows = sub_rows };
        errdefer r.h.deinit();
        try r.step(false);
        try r.step(true);
        for (0..12) |_| try r.step(false);
        return r;
    }

    fn row(ui: *core.State, name: []const u8, i: usize) !core.Signal {
        _ = try ui.setNext(.pref_width, .px(100, 1));
        _ = try ui.setNext(.pref_height, .px(30, 1));
        return ui.signalFromBox(try ui.buildBoxFromPrint(flag.clickable | flag.draw_text, "{s}_{d}", .{ name, i }));
    }

    fn step(r: *Rig, open: bool) !void {
        const ui = try r.h.begin();
        _ = try ui.push(.font_size, 20);
        _ = try ui.setNext(.pref_width, .px(20, 1));
        _ = try ui.setNext(.pref_height, .px(10, 1));
        const button = try ui.buildBoxFromString(flag.clickable, "button");
        if (open) ui.ctxMenuOpen(menu_key, button.key, .{ .x = 20, .y = 10 });
        const is_open = try ui.beginCtxMenu(menu_key);
        if (is_open) for (0..r.rows) |i| {
            const sig = try row(ui, "row", i);
            if (sig.clicked()) r.clicked = i;
            if (r.sub_rows != 0) ui.submenuRow(sig, if (i == 1) sub_key else null);
        };
        try ui.endCtxMenu();
        if (is_open and try ui.beginSubmenu(sub_key)) {
            for (0..r.sub_rows) |i| if ((try row(ui, "sub", i)).clicked()) {
                r.sub_clicked = i;
            };
            try ui.endSubmenu();
        }
        _ = ui.pop(.font_size);
        try r.h.end();
    }

    fn rest(r: *Rig) !void {
        for (0..20) |_| try r.step(false);
    }

    fn find(r: *Rig, name: []const u8) !*Box {
        return harness.findKey(r.h.state.rootBox() orelse return error.TestUnexpectedResult, name) orelse error.TestUnexpectedResult;
    }

    fn mouseOn(r: *Rig, name: []const u8) !void {
        const p = (try r.find(name)).rect.center();
        try r.h.moveMouse(p.x, p.y);
        try r.step(false);
    }

    fn arrow(r: *Rig, x: i32, y: i32) !void {
        try r.h.push(.{ .kind = .navigate, .delta_2s32 = .{ .x = x, .y = y }, .flags = core.event_flag.explicit_directional });
        try r.step(false);
        try r.step(false);
    }

    fn click(r: *Rig) !void {
        try r.h.press(.left);
        try r.h.release(.left);
        try r.step(false);
        try r.step(false);
    }

    /// The row the keyboard has chosen, which is to be seen whole.
    fn chosen(r: *Rig, root: ?*Box) ![]const u8 {
        const menu = root orelse return error.TestUnexpectedResult;
        const b = r.h.state.boxFromKey(menu.default_nav_focus_hot_key) orelse return "";
        const seen = b.clippedRect();
        try testing.expectEqual(b.rect, seen);
        return b.string;
    }
};

test "core: a menu higher than the window scrolls by the wheel and by its strips" {
    var r: Rig = try .init(30, 0);
    defer r.h.deinit();
    const ui = &r.h.state;
    const menu = ui.ctx_menu_root orelse return error.TestUnexpectedResult;
    try testing.expectEqual(0, menu.rect.min.y);
    try testing.expectEqual(300, menu.rect.max.y);
    try testing.expectEqual(100, menu.rect.size().x);
    try testing.expect((try r.find("row_29")).clippedRect().size().y <= 0);

    // the wheel, as far as there are rows and no further
    try r.h.moveMouse(60, 150);
    for (0..40) |_| {
        try r.h.push(.{ .kind = .scroll, .delta_2f32 = .{ .x = 0, .y = 120 } });
        try r.step(false);
    }
    try r.rest();
    const last = try r.find("row_29");
    try testing.expectEqual(last.rect, last.clippedRect());
    try testing.expect(last.rect.max.y > 220);
    try r.mouseOn("row_29");
    try r.click();
    try testing.expectEqual(29, r.clicked);

    // resting on the strip above goes back up
    try r.mouseOn("###menu_up");
    try testing.expect(ui.animating());
    for (0..200) |_| try r.step(false);
    const first = try r.find("row_0");
    try testing.expectEqual(first.rect, first.clippedRect());
    try testing.expect(!ui.animating());
}

test "core: the arrow keys reach every row of a menu higher than the window, in view" {
    var r: Rig = try .init(30, 0);
    defer r.h.deinit();
    var buf: [16]u8 = undefined;
    for (0..30) |i| {
        try r.arrow(0, 1);
        try r.rest();
        try testing.expectEqualStrings(try std.fmt.bufPrint(&buf, "row_{d}", .{i}), try r.chosen(r.h.state.ctx_menu_root));
    }
    for (0..29) |_| try r.arrow(0, -1);
    try r.rest();
    try testing.expectEqualStrings("row_0", try r.chosen(r.h.state.ctx_menu_root));
    try r.h.push(.{ .kind = .press, .slot = .accept, .key = .@"return" });
    try r.step(false);
    try testing.expectEqual(0, r.clicked);

    // a window high enough, and it scrolls no more
    r.h.size.y = 1200;
    try r.rest();
    try testing.expect(!r.h.state.ctx_menu_items.tall);
    try testing.expectEqual(20 + 30 * 30 + 20, (r.h.state.ctx_menu_root orelse return error.TestUnexpectedResult).rect.size().y);
}

test "core: the keyboard goes into a submenu and comes back" {
    var r: Rig = try .init(4, 30);
    defer r.h.deinit();
    const ui = &r.h.state;
    // nothing to the right of a row that opens none
    try r.arrow(0, 1);
    try r.arrow(1, 0);
    try testing.expect(!ui.submenuIsOpen(sub_key));
    try r.arrow(0, 1);
    try r.arrow(1, 0);
    try r.rest();
    try testing.expect(ui.submenuIsOpen(sub_key));
    try testing.expectEqualStrings("sub_0", try r.chosen(ui.submenu.root));
    for (0..29) |_| try r.arrow(0, 1);
    try r.rest();
    try testing.expectEqualStrings("sub_29", try r.chosen(ui.submenu.root));

    // left, and Escape, close it alone; the row is chosen still
    try r.arrow(-1, 0);
    try testing.expect(!ui.submenuIsOpen(sub_key) and ui.ctxMenuIsOpen(menu_key));
    try testing.expectEqualStrings("row_1", try r.chosen(ui.ctx_menu_root));
    try r.h.push(.{ .kind = .press, .slot = .accept, .key = .@"return" });
    try r.step(false);
    try r.rest();
    try testing.expect(ui.submenuIsOpen(sub_key) and ui.submenu.focused);
    try r.h.push(.{ .kind = .press, .slot = .cancel, .key = .esc });
    try r.step(false);
    try testing.expect(!ui.submenuIsOpen(sub_key) and ui.ctxMenuIsOpen(menu_key));
    try r.h.push(.{ .kind = .press, .slot = .cancel, .key = .esc });
    try r.step(false);
    try r.step(false);
    try testing.expect(!ui.anyCtxMenuIsOpen());
}

test "core: the mouse opens a submenu beside its row, and closes it by resting on another" {
    var r: Rig = try .init(4, 2);
    defer r.h.deinit();
    const ui = &r.h.state;
    try r.mouseOn("row_1");
    try r.rest();
    try testing.expect(ui.submenuIsOpen(sub_key) and !ui.submenu.focused);
    const menu = ui.ctx_menu_root orelse return error.TestUnexpectedResult;
    const sub = ui.submenu.root orelse return error.TestUnexpectedResult;
    try testing.expectEqual(menu.rect.max.x, sub.rect.min.x);
    try testing.expectEqual((try r.find("row_1")).rect.min.y, (try r.find("sub_0")).rect.min.y);

    // across the next row on the way to it
    try r.mouseOn("row_2");
    try testing.expect(ui.animating());
    try r.mouseOn("sub_1");
    try r.rest();
    try testing.expect(ui.submenuIsOpen(sub_key));
    try r.click();
    try testing.expectEqual(1, r.sub_clicked);
    try testing.expect(r.clicked == null and ui.anyCtxMenuIsOpen());

    try r.mouseOn("row_2");
    try r.rest();
    try testing.expect(!ui.submenuIsOpen(sub_key) and ui.ctxMenuIsOpen(menu_key));
    try testing.expect(!ui.animating());

    // no room at the right: at the left, or over the menu
    r.h.size.x = 190;
    try r.mouseOn("row_1");
    try r.rest();
    try testing.expectEqual(190, sub.rect.max.x);
    // a click outside closes both
    try r.h.moveMouse(10, 290);
    try r.click();
    try testing.expect(!ui.anyCtxMenuIsOpen() and !ui.submenuIsOpen(sub_key));
}
