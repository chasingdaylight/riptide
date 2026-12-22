//! Tests: the panels' frame built in a window of 400 by 300 and driven as
//! the window drives it.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const dark_theme = @import("../../dark_theme.zig");
const fonts = @import("../../core/_test/fonts.zig");
const harness = @import("../../core/_test/harness.zig");
const widgets = @import("../../widgets/__root__.zig");
const Frame = @import("../Frame.zig");
const Panel = @import("../Panel.zig");
const Tree = @import("../Tree.zig");
const View = @import("../View.zig");
const cmds = @import("../../commands/__root__.zig");
const commands = @import("../commands.zig");
const font = @import("rstd").rgl.font.cache;

const testing = std.testing;
const Harness = harness.Harness;

const Counter = struct { builds: u32 = 0 };

fn counted(ctx: View.Context) core.Error!void {
    const c = try ctx.state(Counter);
    c.builds += 1;
    _ = try widgets.label(ctx.ui, ctx.tab.view);
}

const rules = [_]View.Rule{
    .{ .name = "a", .title = "Alpha", .build = counted },
    .{ .name = "b", .title = "Beta", .build = counted },
    .{ .name = "c", .title = "Gamma", .build = counted },
};

pub const Fixture = struct {
    cache: font.Cache,
    h: Harness,
    tree: Tree,
    queue: cmds.Queue,
    frame: Frame,
    left: *Panel,
    right: *Panel,
    main: font.Tag,

    /// A tree of two panels side by side: tabs a and b on the left, c on
    /// the right.
    pub fn init(self: *Fixture) !void {
        self.cache = .init(testing.allocator);
        errdefer self.cache.deinit();
        const main = try fonts.open(&self.cache, fonts.segoe);
        self.h = .init(&self.cache);
        self.h.theme = dark_theme.theme;
        self.tree = try .init(testing.allocator, .x);
        self.left = self.tree.root;
        self.right = try self.tree.split(self.left, .right);
        _ = try self.tree.openTab(self.left, "a");
        _ = try self.tree.openTab(self.left, "b");
        _ = try self.tree.openTab(self.right, "c");
        self.tree.focusTab(self.left, self.left.tabs.items[0]);
        self.tree.focusPanel(self.left);
        self.queue = .init(testing.allocator);
        self.frame = .init(testing.allocator, &self.tree, &rules, &self.queue, &commands.specs);
        self.main = main;
    }

    pub fn deinit(self: *Fixture) void {
        self.frame.deinit();
        self.queue.deinit();
        self.tree.deinit();
        self.h.deinit();
        self.cache.deinit();
    }

    /// A frame built; the commands it asks for wait.
    pub fn build(self: *Fixture) !void {
        const ui = try self.h.begin();
        _ = try ui.push(.font, self.main);
        _ = try ui.push(.font_size, 11);
        try self.frame.build(ui, .{ .min = .{ .x = 2, .y = 40 }, .max = .{ .x = 398, .y = 270 } });
        try self.h.end();
    }

    pub fn step(self: *Fixture) !void {
        try self.build();
        try self.frame.applyCommands();
    }

    pub fn box(self: *Fixture, comptime fmt: []const u8, args: anytype) !*core.Box {
        var buf: [64]u8 = undefined;
        const string = try std.mem.print(&buf, fmt, args);
        const root = self.h.state.rootBox() orelse return error.TestUnexpectedResult;
        return harness.findKey(root, string) orelse error.TestUnexpectedResult;
    }

    pub fn click(self: *Fixture, button: core.MouseButton, p: core.PointF32) !void {
        try self.h.moveMouse(p.x, p.y);
        try self.step();
        try self.h.press(button);
        try self.step();
        try self.h.release(button);
        try self.step();
    }
};

test "frame: pressing a tab selects it and focuses its panel" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const c = f.right.tabs.items[0];
    try f.click(.left, (try f.box("tab_{d}", .{c.id})).rect.center());
    try testing.expectEqual(f.right, f.tree.focused);
    const b = f.left.tabs.items[1];
    try f.click(.left, (try f.box("tab_{d}", .{b.id})).rect.center());
    try testing.expectEqual(b, f.left.selected_tab);
    try testing.expectEqual(f.left, f.tree.focused);
}

test "frame: the selected tab's view is built, with a state of its own" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..3) |_| try f.step();
    const a = f.left.tabs.items[0];
    const c = f.right.tabs.items[0];
    try testing.expectEqual(@as(u32, 3), (try f.frame.states.get(Counter, a.id)).builds);
    try testing.expectEqual(@as(u32, 3), (try f.frame.states.get(Counter, c.id)).builds);
    // a tab closed takes its state with it
    try f.frame.push(.close_tab, .{ .tab = a.id });
    try f.frame.applyCommands();
    try testing.expect(!f.frame.states.map.contains(a.id));
}

test "frame: a tab's close button and a middle click close it" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const a = f.left.tabs.items[0];
    try f.click(.left, (try f.box("\u{d7}###close_view_{d}", .{a.id})).rect.center());
    try testing.expectEqual(@as(usize, 1), f.left.tabs.items.len);
    try testing.expectEqualStrings("b", (f.left.selected_tab orelse return error.TestUnexpectedResult).view);
    const b = f.left.tabs.items[0];
    for (0..6) |_| try f.step();
    try f.click(.middle, (try f.box("tab_{d}", .{b.id})).rect.center());
    try testing.expectEqual(@as(usize, 0), f.left.tabs.items.len);
}

test "frame: an empty panel offers to close itself" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame.push(.close_tab, .{ .tab = f.right.tabs.items[0].id });
    try f.frame.applyCommands();
    for (0..6) |_| try f.step();
    const button = try f.box("Close Panel", .{});
    try f.click(.left, button.rect.center());
    try testing.expectEqual(f.left, f.tree.root);
}

test "frame: dragging a boundary moves it, no panel under 50 pixels" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const b = (try f.box("###{d}_{d}", .{ f.left.id, f.right.id })).rect.center();
    try f.h.moveMouse(b.x, b.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.moveMouse(b.x + 40, b.y);
    try f.step();
    try testing.expectApproxEqAbs(0.5 + 40.0 / 396.0, f.left.pct_of_parent, 1e-4);
    try testing.expectApproxEqAbs(1, f.left.pct_of_parent + f.right.pct_of_parent, 1e-4);
    try f.h.moveMouse(1000, b.y);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expectApproxEqAbs(50.0 / 396.0, f.right.pct_of_parent, 1e-4);
}

test "frame: the add button focuses its panel and asks for open_tab" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const add = (try f.box("+##add_new_tab_button_{d}", .{f.right.id})).rect.center();
    try f.h.moveMouse(add.x, add.y);
    try f.step();
    try f.h.press(.left);
    try f.build();
    const focus = f.queue.next() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("focus_panel", focus.name);
    const run = f.queue.next() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(cmds.run_command.name, run.name);
    try testing.expectEqualStrings(cmds.Lister.open_tab, run.regs.cmd_name);
    try testing.expectEqual(f.right.id, run.regs.panel);
}

test "frame: a tab's menu runs a panel command" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const c = f.right.tabs.items[0];
    try f.click(.right, (try f.box("tab_{d}", .{c.id})).rect.center());
    for (0..6) |_| try f.step();
    try f.click(.left, (try f.box("###cmd_new_panel_down", .{})).rect.center());
    try testing.expect(!f.right.isLeaf() or f.right.parent != f.tree.root);
    try testing.expectEqual(@as(u64, 2), (f.right.parent orelse return error.TestUnexpectedResult).child_count);
    try testing.expect(f.tree.focused.tabs.items.len == 0);
}
