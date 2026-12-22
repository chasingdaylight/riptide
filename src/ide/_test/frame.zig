//! Tests: the window frame of `riptide ui` built in a window of 400 by 300
//! and driven as the window drives it.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const dark_theme = @import("../../ui/dark_theme.zig");
const fonts = @import("../../ui/core/_test/fonts.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const Frame = @import("../Frame.zig");
const font = @import("rstd").rgl.font.cache;

const testing = std.testing;
const Harness = harness.Harness;

pub const Fixture = struct {
    cache: font.Cache,
    h: Harness,
    frame: Frame,

    pub fn init(self: *Fixture) !void {
        self.cache = .init(testing.allocator);
        errdefer self.cache.deinit();
        const main = try fonts.open(&self.cache, fonts.segoe);
        const code = try fonts.open(&self.cache, fonts.consolas);
        try self.frame.init(testing.allocator, .{ .main = main, .code = code }, null);
        self.h = .init(&self.cache);
        self.h.theme = dark_theme.theme;
    }

    pub fn deinit(self: *Fixture) void {
        self.frame.deinit();
        self.h.deinit();
        self.cache.deinit();
    }

    pub fn step(self: *Fixture) !void {
        try self.frame.beginFrame(&self.h.events, self.h.events_arena.allocator());
        const ui = try self.h.begin();
        try self.frame.build(ui, 96);
        try self.h.end();
    }

    pub fn center(self: *Fixture, string: []const u8) !core.PointF32 {
        const root = self.h.state.rootBox() orelse return error.TestUnexpectedResult;
        const b = harness.findKey(root, string) orelse return error.TestUnexpectedResult;
        return b.rect.center();
    }

    /// Presses and releases `k`, then two frames.
    pub fn key(self: *Fixture, k: core.wm.Key, modifiers: core.wm.Modifiers) !void {
        try self.h.push(.{ .kind = .press, .key = k, .modifiers = modifiers });
        try self.h.push(.{ .kind = .release, .key = k, .modifiers = modifiers });
        try self.step();
        try self.step();
    }

    /// Types `string` as one text event, then two frames.
    pub fn typeText(self: *Fixture, string: []const u8) !void {
        try self.h.push(.{ .kind = .text, .string = string });
        try self.step();
        try self.step();
    }

    pub fn click(self: *Fixture, button: core.MouseButton, string: []const u8) !void {
        const p = try self.center(string);
        try self.h.moveMouse(p.x, p.y);
        try self.step();
        try self.h.press(button);
        try self.step();
        try self.h.release(button);
        try self.step();
        // what the click asked for runs at the start of the next frame
        try self.step();
    }
};

test "ide: a menu opens on press under its name, and hovering another switches to it" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try f.step();
    const file = try f.center("File");
    try f.h.moveMouse(file.x, file.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expect(f.h.state.ctxMenuIsOpen(.fromString(.zero, "File")));
    const window = try f.center("Window");
    try f.h.moveMouse(window.x, window.y);
    try f.step();
    try f.step();
    try testing.expect(f.h.state.ctxMenuIsOpen(.fromString(.zero, "Window")));
}

test "ide: the default layout has four panels, the code focused" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const tree = f.frame.tree;
    var leaves: usize = 0;
    var it: ?*@import("../../ui/panels/Panel.zig") = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) leaves += @intFromBool(p.isLeaf());
    try testing.expectEqual(@as(usize, 4), leaves);
    try testing.expectEqualStrings("hello_zig", (tree.focused.selected_tab orelse return error.TestUnexpectedResult).view);
}

test "ide: the View menu opens a view in the focused panel" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    try f.click(.left, "View");
    for (0..6) |_| try f.step();
    try f.click(.left, "###cmd_watch");
    const focused = f.frame.tree.focused;
    try testing.expectEqual(@as(usize, 3), focused.tabs.items.len);
    try testing.expectEqualStrings("watch", (focused.selected_tab orelse return error.TestUnexpectedResult).view);
    try testing.expectEqualStrings("Watch", f.frame.status);
}

test "ide: the Panel menu splits the focused panel" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    const before = f.frame.tree.focused;
    try f.click(.left, "Panel");
    for (0..6) |_| try f.step();
    try f.click(.left, "###cmd_new_panel_right");
    try testing.expect(f.frame.tree.focused != before);
    try testing.expectEqual(before.next, f.frame.tree.focused);
}

test "ide: Exit in the File menu asks the window to close" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    try f.click(.left, "File");
    for (0..6) |_| try f.step();
    try f.click(.left, "###cmd_exit");
    try testing.expect(f.frame.exit_requested);
}

test "ide: the font size commands change it by a point, within 6 and 72" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try f.frame.queue.push("inc_window_font_size", .{});
    try f.step();
    try testing.expectEqual(@as(f32, 12), f.frame.font_size);
    f.frame.font_size = 6;
    try f.frame.queue.push("dec_window_font_size", .{});
    try f.step();
    try testing.expectEqual(@as(f32, 6), f.frame.font_size);
    try testing.expectEqualStrings("Decrease Window Font Size", f.frame.status);
}

test "ide: reset_to_default_panels brings back the default layout" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try f.frame.queue.push("close_panel", .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try testing.expect(!std.mem.eql(u8, "hello_zig", if (f.frame.tree.focused.selected_tab) |t| t.view else ""));
    try f.frame.queue.push("reset_to_default_panels", .{});
    try f.step();
    try testing.expectEqualStrings("hello_zig", (f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult).view);
}
