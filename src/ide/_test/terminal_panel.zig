//! Tests: a terminal opens in the panel along the bottom of the window, the
//! default layout's or one made the first time (#792), and after that beside the terminals there are, wherever
//! the user put them (#777).

const std = @import("std");
const frame_test = @import("frame.zig");
const beside_terminal = @import("../beside_terminal.zig");
const output_view = @import("../output_view.zig");
const terminal_panel = @import("../terminal_panel.zig");
const terminal_view = @import("../terminal_view.zig");
const command_tabs = @import("../agents/acp/terminals.zig");
const Fake = @import("fake_pty.zig").Fake;
const Profiles = @import("../terminal/Profiles.zig");
const panels = @import("../../ui/__root__.zig").panels;

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Panel = panels.Panel;
const Tree = panels.Tree;

const found = [_]Profiles.Profile{ .{ .name = "First", .command = "first.exe" }, .{ .name = "Agent", .command = "agent.exe", .agent = .claude } };

/// A layout with no panel along the bottom, as the default one was once.
const no_bottom = "window: split_x panels: { 0.7: { selected } 0.3: { 0.25: { files: selected } 0.75: { properties: selected, output } } }";

/// A frame with the layout `layout`, or the default one.
fn open(f: *Fixture, fake: *Fake, layout: ?[]const u8) !void {
    try f.init();
    errdefer f.deinit();
    f.h.size = .{ .x = 1000, .y = 700 };
    f.frame.terminals.starter = .{ .ctx = fake, .start = Fake.start };
    f.frame.terminals.profiles.setHost("packaged");
    f.frame.terminals.profiles.found = &found;
    if (layout) |text| f.frame.panel_frame.resetTree(try panels.config.read(testing.allocator, text));
    try f.step();
}

/// New Terminal, and the tab it opened, which has the focus.
fn newTerminal(f: *Fixture) !*Panel.Tab {
    try f.frame.queue.push("new_terminal", .{ .string = "First" });
    try f.step();
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(terminal_view.name, t.view);
    return t;
}

fn find(tree: *const Tree, view: []const u8) !*Panel.Tab {
    var it: ?*Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, view)) return t;
    };
    return error.TestUnexpectedResult;
}

/// `panel` lies along the bottom, across the whole width, with the share a
/// new one takes.
fn expectBottom(tree: *const Tree, panel: *Panel) !void {
    const r = Panel.targetRect(.{ .max = .{ .x = 1000, .y = 1000 } }, tree.root, panel);
    try testing.expectApproxEqAbs(0, r.min.x, 1);
    try testing.expectApproxEqAbs(1000, r.max.x, 1);
    try testing.expectApproxEqAbs(1000 * (1 - terminal_panel.share), r.min.y, 1);
    try testing.expectApproxEqAbs(1000, r.max.y, 1);
}

test "ide terminal panel: made along the bottom, used again, and found again in the layout read back" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake, no_bottom);
    defer f.deinit();
    const tree = f.frame.tree;
    const first = try newTerminal(&f);
    const panel = first.panel;
    try expectBottom(tree, panel);
    try testing.expectEqual(@as(usize, 1), panel.tabs.items.len);
    // the rest keeps its proportions, above
    const above = tree.root.first orelse return error.TestUnexpectedResult;
    try testing.expectEqual(.x, above.split_axis);
    try testing.expectApproxEqAbs(@as(f32, 0.7), (above.first orelse return error.TestUnexpectedResult).pct_of_parent, 0.001);

    // the next ones beside it, whatever has the focus
    tree.focusPanel(above.firstLeaf());
    try testing.expectEqual(panel, (try newTerminal(&f)).panel);
    tree.focusPanel(above.firstLeaf());
    try f.frame.queue.push("new_agent_terminal", .{});
    try f.step();
    try testing.expectEqual(panel, tree.focused);
    try testing.expectEqual(@as(usize, 3), panel.tabs.items.len);

    // after a restart
    const text = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(text);
    f.frame.panel_frame.resetTree(try panels.config.read(testing.allocator, text));
    try f.step();
    const again = (try find(tree, terminal_view.name)).panel;
    try expectBottom(tree, again);
    tree.focusPanel(tree.root.firstLeaf());
    try testing.expectEqual(again, (try newTerminal(&f)).panel);
    try testing.expectEqual(@as(usize, 4), again.tabs.items.len);

    // its last terminal closed, the empty panel is used again
    while (again.tabs.items.len > 0) tree.closeTab(again.tabs.items[0]);
    tree.focusPanel(tree.root.firstLeaf());
    try testing.expectEqual(again, (try newTerminal(&f)).panel);
}

test "ide terminal panel: a terminal the user moved keeps its panel, and the next one goes there" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake, null);
    defer f.deinit();
    const tree = f.frame.tree;
    const first = try newTerminal(&f);
    const right = (try find(tree, "files")).panel;
    try tree.moveTab(first, right, right.tabs.items[right.tabs.items.len - 1]);
    tree.focusPanel(tree.root.firstLeaf());
    try testing.expectEqual(right, (try newTerminal(&f)).panel);
    try testing.expectEqual(right, first.panel);
}

test "ide terminal panel: one along the bottom already is used, but not the one files open in" {
    var fake: Fake = .{};
    defer fake.deinit();
    {
        var f: Fixture = undefined;
        try open(&f, &fake, "window: panels: { 0.8: { selected } 0.2: { output: selected } }");
        defer f.deinit();
        try testing.expectEqual((try find(f.frame.tree, output_view.name)).panel, (try newTerminal(&f)).panel);
    }
    {
        // the code at the bottom: a third row below it
        var f: Fixture = undefined;
        try open(&f, &fake, "window: panels: { 0.2: { output: selected } 0.8: { selected } }");
        defer f.deinit();
        const t = try newTerminal(&f);
        try expectBottom(f.frame.tree, t.panel);
        try testing.expectEqual(@as(usize, 3), f.frame.tree.root.child_count);
        try testing.expectApproxEqAbs(@as(f32, 0.8 * (1 - terminal_panel.share)), (t.panel.prev orelse return error.TestUnexpectedResult).pct_of_parent, 0.001);
    }
    {
        // one panel in all
        var f: Fixture = undefined;
        try open(&f, &fake, "window: split_x panels: { files: selected }");
        defer f.deinit();
        try expectBottom(f.frame.tree, (try newTerminal(&f)).panel);
    }
}

test "ide terminal panel: a build leaves it whole while a saved layout has Output above, and splits it to the right once Output is there" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake, no_bottom);
    defer f.deinit();
    const tree = f.frame.tree;
    const t = try newTerminal(&f);
    const output = try find(tree, output_view.name);
    const column = output.panel;
    try beside_terminal.showOutput(&f.frame);
    try f.step();
    try expectBottom(tree, t.panel);
    try testing.expectEqual(column, output.panel);
    try testing.expectEqual(output, column.selected_tab);
    try testing.expectEqual(t.panel, tree.focused);

    // the user drags Output in, and goes back to the terminal
    try tree.moveTab(output, t.panel, t);
    tree.focusTab(t.panel, t);
    try beside_terminal.showOutput(&f.frame);
    try f.step();
    try testing.expectEqual(t.panel.next, output.panel);
    try testing.expectEqual(t.panel, tree.focused);
    const r = Panel.targetRect(.{ .max = .{ .x = 1000, .y = 1000 } }, tree.root, t.panel);
    try testing.expectApproxEqAbs(500, r.max.x, 1);

    // the terminal closed, its empty half is the next one's
    const half = t.panel;
    tree.closeTab(t);
    try testing.expectEqual(half, (try newTerminal(&f)).panel);
}

test "ide terminal panel: in the default layout with Output, which a build splits off, and there again once closed" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake, null);
    defer f.deinit();
    const tree = f.frame.tree;
    const output = try find(tree, output_view.name);
    const bottom = output.panel;
    const rows = tree.root.child_count;
    const t = try newTerminal(&f);
    try testing.expectEqual(bottom, t.panel);
    try expectBottom(tree, bottom);

    try beside_terminal.showOutput(&f.frame);
    try f.step();
    try testing.expectEqual(bottom.next, output.panel);
    try testing.expectEqual(t, bottom.selected_tab);
    try testing.expectEqual(bottom, tree.focused);
    const r = Panel.targetRect(.{ .max = .{ .x = 1000, .y = 1000 } }, tree.root, bottom);
    try testing.expectApproxEqAbs(500, r.max.x, 1);
    try testing.expectEqual(rows, tree.root.child_count);

    // the other views stay in its half, which is still the one for a terminal
    tree.closeTab(t);
    try testing.expect(bottom.tabs.items.len > 0);
    tree.focusPanel(tree.root.firstLeaf());
    try testing.expectEqual(bottom, (try newTerminal(&f)).panel);
    try testing.expectEqual(rows, tree.root.child_count);
}

test "ide terminal panel: with the default layout's code panel split, the bottom is still the terminals'" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake, null);
    defer f.deinit();
    const tree = f.frame.tree;
    _ = try tree.split(tree.focused, .right);
    try testing.expectEqual((try find(tree, output_view.name)).panel, (try newTerminal(&f)).panel);
}

test "ide terminal panel: an agent's command opens there without the focus, over no terminal that has it" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake, null);
    defer f.deinit();
    const tree = f.frame.tree;
    const large = tree.focused;
    const agent = try tree.openTab(large, "agent");
    const command = try command_tabs.openTab(&f.frame, agent.id);
    try expectBottom(tree, command.panel);
    try testing.expectEqual(command, command.panel.selected_tab);
    try testing.expectEqual(large, tree.focused);

    const t = try newTerminal(&f);
    try testing.expectEqual(command.panel, t.panel);
    const behind = try command_tabs.openTab(&f.frame, agent.id);
    try testing.expectEqual(t.panel, behind.panel);
    try testing.expectEqual(t, t.panel.selected_tab);
    try testing.expectEqual(t.panel, tree.focused);
}
