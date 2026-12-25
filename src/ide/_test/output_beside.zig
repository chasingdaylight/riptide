//! Tests: the Output view shown for a build or a run splits the panel of a
//! terminal that has the focus once, and goes beside it (#749); where it
//! covers no such tab it is selected in its panel, as before.

const std = @import("std");
const frame_test = @import("frame.zig");
const broken = @import("../../project/_test/building.zig");
const output_beside = @import("../output_beside.zig");
const output_view = @import("../output_view.zig");
const terminal_view = @import("../terminal_view.zig");
const agent_view = @import("../agents/acp/view.zig");
const Fake = @import("fake_pty.zig").Fake;
const panels = @import("../../ui/__root__.zig").panels;

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Panel = panels.Panel;
const Tree = panels.Tree;

fn open(f: *Fixture, fake: *Fake) !void {
    try f.init();
    f.h.size = .{ .x = 1000, .y = 700 };
    f.frame.terminals.starter = .{ .ctx = fake, .start = Fake.start };
    f.frame.terminals.profiles.setHost("packaged");
}

fn tabOf(tree: *const Tree, view: []const u8) !*Panel.Tab {
    var it: ?*Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, view)) return t;
    };
    return error.TestUnexpectedResult;
}

fn leaves(tree: *const Tree) usize {
    var n: usize = 0;
    var it: ?*Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) n += @intFromBool(p.isLeaf());
    return n;
}

/// A tab of `view` opened in the Output view's panel, with the focus.
fn openOver(f: *Fixture, view: []const u8) !*Panel.Tab {
    const panel = (try tabOf(f.frame.tree, output_view.name)).panel;
    const t = try f.frame.tree.openTab(panel, view);
    f.frame.tree.focusPanel(panel);
    try f.step();
    return t;
}

/// The Output tab is alone in the panel right of `tab`'s, both selected,
/// and `tab` has the focus.
fn expectBeside(tree: *const Tree, tab: *Panel.Tab) !void {
    const output = try tabOf(tree, output_view.name);
    try testing.expectEqual(tab.panel.next, output.panel);
    try testing.expectEqual(tab.panel.parent, output.panel.parent);
    try testing.expectEqual(.x, (tab.panel.parent orelse return error.TestUnexpectedResult).split_axis);
    try testing.expectEqual(tab.panel.pct_of_parent, output.panel.pct_of_parent);
    try testing.expectEqual(@as(usize, 1), output.panel.tabs.items.len);
    try testing.expectEqual(output, output.panel.selected_tab);
    try testing.expectEqual(tab, tab.panel.selected_tab);
    try testing.expectEqual(tab.panel, tree.focused);
}

test "ide output: a build beside a terminal with the focus splits its panel once, and the layout keeps it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try broken.makeBroken(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    const terminal = try openOver(&f, terminal_view.name);
    const panel = terminal.panel;
    const before = leaves(f.frame.tree);

    try f.frame.queue.push("build", .{});
    try f.step();
    try testing.expectEqualStrings("Building", f.frame.status);
    try expectBeside(f.frame.tree, terminal);
    try testing.expectEqual(panel, terminal.panel);
    try testing.expectEqual(before + 1, leaves(f.frame.tree));
    // what is typed still goes to the shell
    try f.typeText("x");
    try testing.expectEqualStrings("x", fake.written.items);

    // the next build uses the same half, whatever is over the Output tab there
    const half = (try tabOf(f.frame.tree, output_view.name)).panel;
    _ = try f.frame.tree.openTab(half, "problems");
    try f.frame.queue.push("build", .{});
    try f.step();
    try testing.expectEqual(before + 1, leaves(f.frame.tree));
    try testing.expectEqualStrings(output_view.name, f.shownBeside(output_view.name) orelse "");
    try testing.expectEqual(panel, f.frame.tree.focused);
    f.frame.tree.closeTab(half.tabs.items[1]);

    // the user's file has the split
    var again = try panels.config.read(testing.allocator, try f.frame.userText(a));
    defer again.deinit();
    try testing.expectEqual(before + 1, leaves(&again));
    try expectBeside(&again, try tabOf(&again, terminal_view.name));

    try f.frame.queue.push("stop_build", .{});
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    for (0..9000) |_| {
        try f.step();
        if (!p.build.running()) return;
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    return error.Timeout;
}

test "ide output: beside an agent's tab that has the focus too" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const agent = try openOver(&f, agent_view.name);
    try output_beside.show(&f.frame);
    try f.step();
    try expectBeside(f.frame.tree, agent);
}

test "ide output: in another panel than the terminal's it is selected there" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const tree = f.frame.tree;
    const large = tree.focused;
    const terminal = try tree.openTab(large, terminal_view.name);
    try f.step();
    const before = leaves(tree);
    try output_beside.show(&f.frame);
    try f.step();
    try testing.expectEqual(before, leaves(tree));
    const output = try tabOf(tree, output_view.name);
    try testing.expectEqual(output, output.panel.selected_tab);
    try testing.expectEqual(large, tree.focused);
    try testing.expectEqual(terminal, large.selected_tab);

    // of two Output tabs, the one that covers nothing
    const second = try tree.newTab(large, terminal, output_view.name);
    tree.focusTab(output.panel, null);
    try output_beside.show(&f.frame);
    try testing.expectEqual(before, leaves(tree));
    try testing.expectEqual(output, output.panel.selected_tab);
    try testing.expectEqual(large, second.panel);
    try testing.expectEqual(terminal, large.selected_tab);
}

test "ide output: a terminal without the focus is covered, as any other tab" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const tree = f.frame.tree;
    const large = tree.focused;
    const terminal = try openOver(&f, terminal_view.name);
    tree.focusPanel(large);
    const before = leaves(tree);
    try output_beside.show(&f.frame);
    try f.step();
    try testing.expectEqual(before, leaves(tree));
    const output = try tabOf(tree, output_view.name);
    try testing.expectEqual(terminal.panel, output.panel);
    try testing.expectEqual(output, output.panel.selected_tab);
    try testing.expectEqual(large, tree.focused);
}
