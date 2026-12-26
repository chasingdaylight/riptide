//! Tests: every menu fits a window of the size RIPTIDE opens with, and in
//! a small one, or with a large font, each of its commands can be reached
//! with the keyboard and is seen (#901).

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const commands = @import("../commands.zig");
const frame_test = @import("frame.zig");
const top_bar = @import("../top_bar.zig");
const view_menu = @import("../view_menu.zig");
const Spec = @import("../../ui/commands/__root__.zig").Spec;

const testing = std.testing;
const Fixture = frame_test.Fixture;
const State = core.State;

fn rest(f: *Fixture) !void {
    for (0..12) |_| try f.step();
}

fn down(f: *Fixture) !void {
    try f.key(.down, 0);
    try rest(f);
}

/// Goes down the menu, or the submenu, and counts its rows, each seen
/// whole when it is chosen; stops at the last.
fn walk(f: *Fixture, sub: bool) !usize {
    const s = &f.h.state;
    const root = (if (sub) s.submenu.root else s.ctx_menu_root) orelse return error.TestUnexpectedResult;
    var rows: usize = 0;
    var last_y: f32 = -1;
    while (rows < 100) {
        const b = s.boxFromKey(root.default_nav_focus_hot_key) orelse return rows;
        if (b.rect.min.y <= last_y and last_y - b.rect.min.y > b.rect.size().y * 3) return rows;
        try testing.expectEqual(b.rect.size().y, b.clippedRect().size().y);
        last_y = b.rect.min.y;
        rows += 1;
        try down(f);
    }
    return error.TestUnexpectedResult;
}

fn commandsIn(items: []const []const u8) usize {
    var n: usize = 0;
    for (items) |i| n += @intFromBool(i.len != 0);
    return n;
}

test "ide tall menus: each fits the window RIPTIDE opens with" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    // 1280 by 800 without the frame and the title
    f.h.size = .{ .x = 1264, .y = 761 };
    try rest(&f);
    const s = &f.h.state;
    for (top_bar.menus) |m| {
        try f.click(.left, m.name);
        try rest(&f);
        try testing.expect(s.ctxMenuIsOpen(.fromString(.zero, m.name)));
        try testing.expect(!s.ctx_menu_items.tall);
        for (m.submenus) |*sub| {
            try f.click(.left, try s.buildArena().print("###sub_{s}", .{sub.name}));
            try rest(&f);
            try testing.expect(s.submenuIsOpen(.fromString(.zero, sub.name)));
            try testing.expect(!s.submenu.items.tall);
        }
        s.ctxMenuClose();
        try rest(&f);
    }
}

test "ide tall menus: the keyboard reaches each command in a small window, and with a large font" {
    for ([_]struct { core.PointF32, f32 }{ .{ .{ .x = 700, .y = 260 }, 0 }, .{ .{ .x = 1264, .y = 761 }, 14 } }) |c| {
        var f: Fixture = undefined;
        try f.init();
        defer f.deinit();
        f.h.size = c[0];
        f.frame.font_size += @trunc(c[1]);
        try rest(&f);
        const s = &f.h.state;
        for (top_bar.menus) |m| {
            if (m.custom != null) continue;
            s.ctxMenuOpen(.fromString(.zero, m.name), (s.rootBox() orelse return error.TestUnexpectedResult).key, .zero);
            try rest(&f);
            try down(&f);
            try testing.expectEqual(commandsIn(m.items), try walk(&f, false));
            for (m.submenus) |sub| {
                // back down to its row, and into it
                var tries: usize = 0;
                while (!s.submenuIsOpen(.fromString(.zero, sub.name))) : (tries += 1) {
                    try testing.expect(tries < 60);
                    try f.key(.left, 0);
                    try down(&f);
                    try f.key(.right, 0);
                }
                try rest(&f);
                try testing.expectEqual(commandsIn(sub.items), try walk(&f, true));
            }
            s.ctxMenuClose();
            try rest(&f);
        }
    }
}

test "ide tall menus: no letter is given twice in a menu, and each is in its title" {
    for (top_bar.menus) |m| {
        try letters(m.items, m.codepoints, m.submenus);
        for (m.submenus) |sub| try letters(sub.items, sub.codepoints, &.{});
    }
}

fn letters(items: []const []const u8, codepoints: []const u21, submenus: anytype) !void {
    for (items, codepoints, 0..) |name, cp, i| {
        if (cp == 0) continue;
        for (codepoints[0..i]) |other| try testing.expect(other != cp);
        var title: []const u8 = if (Spec.fromName(&commands.table, name)) |s| s.display_name else "";
        for (submenus) |*sub| if (std.mem.eql(u8, sub.name, name)) {
            title = sub.title;
        };
        testing.expect(std.ascii.findIgnoreCase(title, &.{@intCast(cp)}) != null) catch |err| {
            std.debug.print("{s} has no {u}\n", .{ name, cp });
            return err;
        };
    }
}

test "ide tall menus: a view in a submenu opens by letters alone" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1264, .y = 761 };
    try rest(&f);
    f.frame.panel_frame.menu_bar.focused = true;
    try f.typeText("v");
    try f.typeText("e");
    try testing.expect(f.h.state.submenuIsOpen(.fromString(.zero, view_menu.submenus[0].name)));
    try rest(&f);
    // beside the menu at the size RIPTIDE opens with
    const s = &f.h.state;
    const menu = s.ctx_menu_root orelse return error.TestUnexpectedResult;
    const sub = s.submenu.root orelse return error.TestUnexpectedResult;
    try testing.expectEqual(menu.rect.max.x, sub.rect.min.x);
    try testing.expect(sub.rect.max.x <= f.h.size.x);
    // back in the menu, its row is chosen; the letter opens it again
    try f.key(.left, 0);
    try rest(&f);
    try testing.expect(!s.submenuIsOpen(.fromString(.zero, view_menu.submenus[0].name)));
    try testing.expectEqual(s.submenu.anchor, menu.default_nav_focus_hot_key);
    try f.typeText("e");
    try rest(&f);
    try f.typeText("e");
    try f.step();
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());
    try testing.expectEqualStrings("types", f.shownBeside("types") orelse "");
}
