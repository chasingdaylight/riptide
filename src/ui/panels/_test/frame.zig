//! Tests: the panels' frame built in a window of 400 by 300 and driven as
//! the window drives it.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const themes = @import("../../themes/__root__.zig");
const fonts = @import("../../core/_test/fonts.zig");
const harness = @import("../../core/_test/harness.zig");
const icons = @import("../../icons/__root__.zig");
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
    theme_arena: std.heap.ArenaAllocator,

    /// A tree of two panels side by side: tabs a and b on the left, c on
    /// the right.
    pub fn init(self: *Fixture) !void {
        self.cache = .init(testing.allocator);
        errdefer self.cache.deinit();
        const main = try fonts.open(&self.cache, fonts.main);
        self.h = .init(&self.cache);
        self.theme_arena = .init(testing.allocator);
        errdefer self.theme_arena.deinit();
        const none: themes.Settings = .init(testing.allocator);
        self.h.theme = try none.build(self.theme_arena.allocator(), null);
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
        self.theme_arena.deinit();
    }

    /// A frame built; the commands it asks for wait.
    pub fn build(self: *Fixture) !void {
        const ui = try self.h.begin();
        _ = try ui.push(.font, self.main);
        _ = try ui.push(.font_size, 11);
        // as the IDE has it, for the rows of a menu
        _ = try ui.push(.pref_height, .px(12, 1));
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

    /// A point on the title of the tab `id`, left of its buttons.
    pub fn tabTitle(self: *Fixture, id: Panel.Id) !core.PointF32 {
        const r = (try self.box("tab_{d}", .{id})).rect;
        return .{ .x = r.min.x + 6, .y = r.center().y };
    }
};

test "frame: pressing a tab selects it and focuses its panel" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const c = f.right.tabs.items[0];
    try f.click(.left, try f.tabTitle(c.id));
    try testing.expectEqual(f.right, f.tree.focused);
    const b = f.left.tabs.items[1];
    try f.click(.left, try f.tabTitle(b.id));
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
    try f.click(.middle, try f.tabTitle(b.id));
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
    try f.click(.right, try f.tabTitle(c.id));
    for (0..6) |_| try f.step();
    try f.click(.left, (try f.box("###cmd_new_panel_down", .{})).rect.center());
    try testing.expect(!f.right.isLeaf() or f.right.parent != f.tree.root);
    try testing.expectEqual(@as(u64, 2), (f.right.parent orelse return error.TestUnexpectedResult).child_count);
    try testing.expect(f.tree.focused.tabs.items.len == 0);
}

/// The animated edge `part` (`x0`, `y0`, `x1`, `y1`) of panel `id`, as a
/// fraction of the content.
fn animated(f: *Fixture, id: Panel.Id, part: []const u8) !f32 {
    var buf: [64]u8 = undefined;
    const string = try std.mem.print(&buf, "panel_{d}_{s}", .{ id, part });
    const node = f.h.state.anim_cache.nodes.get(core.Key.fromString(.zero, string).v) orelse return error.TestUnexpectedResult;
    return node.current;
}

test "frame: a new panel grows from the edge of the panel it was split from" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    // along the parent's axis: from the right panel's right edge
    const right_x1 = try animated(&f, f.right.id, "x1");
    try f.frame.push(.new_panel_right, .{ .panel = f.right.id });
    try f.frame.applyCommands();
    const along = f.tree.focused;
    try f.build();
    try testing.expectApproxEqAbs(right_x1, try animated(&f, along.id, "x1"), 1e-4);
    const along_x0 = try animated(&f, along.id, "x0");
    for (0..60) |_| try f.step();
    try testing.expect(along_x0 > try animated(&f, along.id, "x0") + 0.1);
    // across it: from the bottom of the panel split
    const right_y1 = try animated(&f, f.right.id, "y1");
    try f.frame.push(.new_panel_down, .{ .panel = f.right.id });
    try f.frame.applyCommands();
    const across = f.tree.focused;
    try f.build();
    try testing.expectApproxEqAbs(right_y1, try animated(&f, across.id, "y1"), 1e-4);
    const across_y0 = try animated(&f, across.id, "y0");
    for (0..60) |_| try f.step();
    try testing.expect(across_y0 > try animated(&f, across.id, "y0") + 0.1);
}

test "frame: the focused panel's zoom button zooms it over the others, which fade, and back" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| try f.step();
    const c = f.right.tabs.items[0];
    const a = f.left.tabs.items[0];
    // only the focused panel has the button
    try testing.expectError(error.TestUnexpectedResult, f.box("{s}##zoom_panel_button_{d}", .{ icons.text(.window), f.right.id }));
    try f.click(.left, (try f.box("{s}##zoom_panel_button_{d}", .{ icons.text(.window), f.left.id })).rect.center());
    try testing.expectEqual(f.left, f.tree.zoom_root);
    for (0..60) |_| try f.step();
    // the left panel fills the content, and the right one is not built
    try testing.expectApproxEqAbs(@as(f32, 396), (try f.box("panel_box_{d}", .{f.left.id})).rect.size().x, 8);
    try testing.expectError(error.TestUnexpectedResult, f.box("tab_{d}", .{c.id}));
    try testing.expect((try f.box("tab_{d}", .{a.id})).rect.size().x > 0);
    try f.click(.left, (try f.box("{s}##zoom_panel_button_{d}", .{ icons.text(.window_restore), f.left.id })).rect.center());
    try testing.expectEqual(null, f.tree.zoom_root);
    for (0..60) |_| try f.step();
    _ = try f.box("tab_{d}", .{c.id});
}

test "frame: a tab selected past the bar's end is scrolled into view (#518)" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    for (0..6) |_| _ = try f.tree.openTab(f.left, "c");
    f.tree.focusTab(f.left, f.left.tabs.items[0]);
    for (0..3) |_| try f.step();
    const bar = try f.box("tab_bar_{d}", .{f.left.id});
    try testing.expectEqual(0, bar.view_off.x);

    // the last tab, out of view to the right, comes into view
    const last = f.left.tabs.items[f.left.tabs.items.len - 1];
    f.tree.focusTab(f.left, last);
    for (0..40) |_| try f.step();
    const r = (try f.box("tab_{d}", .{last.id})).rect;
    try testing.expect(bar.view_off.x > 0);
    try testing.expect(r.min.x >= bar.rect.min.x and r.max.x <= bar.rect.max.x);

    // the bar stays where it is scrolled while the selection stays
    bar.view_off_target.x = 10;
    for (0..40) |_| try f.step();
    try testing.expectEqual(10, bar.view_off_target.x);

    // the first tab, out of view to the left, comes back into view
    const first = f.left.tabs.items[0];
    f.tree.focusTab(f.left, first);
    for (0..40) |_| try f.step();
    try testing.expect((try f.box("tab_{d}", .{first.id})).rect.min.x >= bar.rect.min.x);
}

test "frame: the selected tab stays in view when a split narrows its bar (#749)" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try f.tree.openTab(f.left, "c");
    const last = f.left.tabs.items[f.left.tabs.items.len - 1];
    f.tree.focusTab(f.left, last);
    for (0..40) |_| try f.step();
    try f.frame.push(.new_panel_right, .{ .panel = f.left.id });
    for (0..60) |_| try f.step();
    const bar = (try f.box("tab_bar_{d}", .{f.left.id})).rect;
    const r = (try f.box("tab_{d}", .{last.id})).rect;
    try testing.expect(r.min.x >= bar.min.x and r.max.x <= bar.max.x);
}
