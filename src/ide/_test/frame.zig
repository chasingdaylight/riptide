//! Tests: the window frame of `riptide ui` built in a window of 400 by 500
//! and driven as the window drives it.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const fonts = @import("../../ui/core/_test/fonts.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const Frame = @import("../Frame.zig");
const Panel = @import("../../ui/panels/Panel.zig");
const PopupKeys = @import("../PopupKeys.zig");
const output_views = @import("../output_views.zig");
const terminal_panel = @import("../terminal_panel.zig");
const font = @import("rstd").rgl.font.cache;

const testing = std.testing;
const Harness = harness.Harness;

pub const Fixture = struct {
    cache: font.Cache,
    h: Harness,
    frame: Frame,

    pub fn init(self: *Fixture) !void {
        return self.initWith(testing.allocator);
    }

    /// With what the frame keeps in `gpa`, over `testing.allocator`.
    pub fn initWith(self: *Fixture, gpa: std.mem.Allocator) !void {
        return self.initUser(gpa, null);
    }

    /// `initWith`, with the text of a user's file.
    pub fn initUser(self: *Fixture, gpa: std.mem.Allocator, user: ?[]const u8) !void {
        self.cache = .init(testing.allocator);
        errdefer self.cache.deinit();
        const main = try fonts.open(&self.cache, fonts.main);
        const code = try fonts.open(&self.cache, fonts.code);
        try self.frame.init(gpa, .{ .main = main, .code = code }, user);
        // on in its own tests only
        self.frame.analysis.on = false;
        self.h = .init(&self.cache);
        // room for a few lines in each panel of the default layout
        self.h.size = .{ .x = 400, .y = 500 };
        self.h.theme = self.frame.theme;
    }

    pub fn deinit(self: *Fixture) void {
        self.frame.deinit();
        self.h.deinit();
        self.cache.deinit();
    }

    /// Opens two small files, as text tabs of the code panel.
    pub fn openSamples(self: *Fixture) !void {
        for ([_][]const u8{ "hello.zig", "hello.c" }, [_][]const u8{ "const std = @import(\"std\");\n", "int main(void) { return 0; }\n" }) |name, body| {
            _ = try self.frame.documents.adopt(name, try testing.allocator.dupe(u8, body));
            try self.frame.openFile(name);
        }
        self.frame.tree.focusTab(self.frame.tree.focused, self.frame.tree.focused.tabs.items[0]);
    }

    /// The tab shown in the panel that has the view `view`; null for none.
    pub fn shownBeside(self: *Fixture, view: []const u8) ?[]const u8 {
        var it: ?*Panel = self.frame.tree.root;
        while (it) |p| : (it = p.nextPre(self.frame.tree.root)) for (p.tabs.items) |t| {
            if (!std.mem.eql(u8, t.view, view)) continue;
            return (p.selected_tab orelse return null).view;
        };
        return null;
    }

    /// Selects the first tab of the view `view` in its panel; the focus stays.
    pub fn select(self: *Fixture, view: []const u8) !void {
        var it: ?*Panel = self.frame.tree.root;
        while (it) |p| : (it = p.nextPre(self.frame.tree.root)) for (p.tabs.items) |t| {
            if (std.mem.eql(u8, t.view, view)) return self.frame.tree.focusTab(p, t);
        };
        return error.TestUnexpectedResult;
    }

    pub fn step(self: *Fixture) !void {
        try self.frame.beginFrame(&self.h.events, self.h.events_arena.allocator());
        self.h.theme = self.frame.theme;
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

    /// Answers the popup by `k` (Return or Escape), pressed once the popup
    /// takes keys.
    pub fn popupKey(self: *Fixture, k: core.wm.Key) !void {
        self.h.now_us += PopupKeys.delay_us;
        try self.key(k, 0);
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
    // the File menu is taller than the small window, which would move it over the bar
    f.h.size = .{ .x = 800, .y = 600 };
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

fn leafCount(tree: *const @import("../../ui/panels/Tree.zig")) usize {
    var leaves: usize = 0;
    var it: ?*@import("../../ui/panels/Panel.zig") = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) leaves += @intFromBool(p.isLeaf());
    return leaves;
}

test "ide: the default layout has five panels, the code focused" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const tree = f.frame.tree;
    try testing.expectEqual(@as(usize, 5), leafCount(tree));
    try testing.expectEqual(@as(usize, 0), tree.focused.tabs.items.len);
    try testing.expectEqual(tree.root.firstLeaf(), tree.focused);
}

test "ide: the default layout has the views that report a result along the bottom, Output shown, the debugger's on the right" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const root = f.frame.tree.root;
    const bottom = root.last orelse return error.TestUnexpectedResult;
    const r = Panel.targetRect(.{ .max = .{ .x = 1000, .y = 1000 } }, root, bottom);
    try testing.expectApproxEqAbs(0, r.min.x, 1);
    try testing.expectApproxEqAbs(1000, r.max.x, 1);
    try testing.expectApproxEqAbs(1000 * (1 - terminal_panel.share), r.min.y, 1);
    try testing.expectApproxEqAbs(1000, r.max.y, 1);
    try expectViews(bottom, &output_views.names, "output");
    const column = (root.first orelse return error.TestUnexpectedResult).last orelse return error.TestUnexpectedResult;
    const files = column.first orelse return error.TestUnexpectedResult;
    try expectViews(files, &.{ "files", "toolbox" }, "files");
    try expectViews(files.next orelse return error.TestUnexpectedResult, &.{ "properties", "watch", "locals", "call_stack", "registers" }, "properties");
    try expectViews(column.last orelse return error.TestUnexpectedResult, &.{"symbols"}, "symbols");
}

fn expectViews(panel: *const Panel, views: []const []const u8, selected: []const u8) !void {
    try testing.expectEqual(views.len, panel.tabs.items.len);
    for (views, panel.tabs.items) |v, t| try testing.expectEqualStrings(v, t.view);
    try testing.expectEqualStrings(selected, (panel.selected_tab orelse return error.TestUnexpectedResult).view);
}

test "ide: a file opens in a half of the default layout's code panel, not over Output" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const tree = f.frame.tree;
    const code = tree.focused;
    _ = try tree.split(code, .right);
    tree.focusPanel(tree.root.last orelse return error.TestUnexpectedResult);
    try f.openSamples();
    try testing.expectEqual(code, tree.focused);
    try testing.expectEqual(@as(usize, 2), code.tabs.items.len);
}

test "ide: the View menu opens a view in the focused panel" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    try f.click(.left, "View");
    for (0..6) |_| try f.step();
    try f.click(.left, "###cmd_undo_tree");
    const focused = f.frame.tree.focused;
    try testing.expectEqual(@as(usize, 1), focused.tabs.items.len);
    try testing.expectEqualStrings("undo_tree", (focused.selected_tab orelse return error.TestUnexpectedResult).view);
    try testing.expectEqualStrings("Undo Tree", f.frame.status);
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
    try testing.expectEqual(@as(usize, 4), leafCount(f.frame.tree));
    try f.frame.queue.push("reset_to_default_panels", .{});
    try f.step();
    try testing.expectEqual(f.frame.tree.root.firstLeaf(), f.frame.tree.focused);
    try testing.expectEqual(@as(usize, 0), f.frame.tree.focused.tabs.items.len);
}
