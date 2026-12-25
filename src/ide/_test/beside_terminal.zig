//! Tests: the Output view shown for a build or a run, the Tests view for a
//! run of the tests, and the Find Results view for Find in Files, split the
//! panel of a terminal that has the focus once, and go beside it (#749, #762,
//! #792); where they cover no such tab they are selected in their panel, as
//! before.

const std = @import("std");
const frame_test = @import("frame.zig");
const broken = @import("../../project/_test/building.zig");
const beside_terminal = @import("../beside_terminal.zig");
const find_view = @import("../find_view.zig");
const output_view = @import("../output_view.zig");
const terminal_view = @import("../terminal_view.zig");
const tests_view = @import("../tests_view.zig");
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

/// The tab of `view` is alone in the panel right of `tab`'s, both selected,
/// and `tab` has the focus.
fn expectBeside(tree: *const Tree, tab: *Panel.Tab, view: []const u8) !void {
    const shown = try tabOf(tree, view);
    try testing.expectEqual(tab.panel.next, shown.panel);
    try testing.expectEqual(tab.panel.parent, shown.panel.parent);
    try testing.expectEqual(.x, (tab.panel.parent orelse return error.TestUnexpectedResult).split_axis);
    try testing.expectEqual(tab.panel.pct_of_parent, shown.panel.pct_of_parent);
    try testing.expectEqual(@as(usize, 1), shown.panel.tabs.items.len);
    try testing.expectEqual(shown, shown.panel.selected_tab);
    try testing.expectEqual(tab, tab.panel.selected_tab);
    try testing.expectEqual(tab.panel, tree.focused);
}

fn stopBuild(io: Io, f: *Fixture) !void {
    try f.frame.queue.push("stop_build", .{});
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    for (0..9000) |_| {
        try f.step();
        if (!p.build.running()) return;
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    return error.Timeout;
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
    try expectBeside(f.frame.tree, terminal, output_view.name);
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
    try expectBeside(&again, try tabOf(&again, terminal_view.name), output_view.name);

    try stopBuild(io, &f);
}

test "ide output: beside an agent's tab that has the focus too" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const agent = try openOver(&f, agent_view.name);
    try beside_terminal.showOutput(&f.frame);
    try f.step();
    try expectBeside(f.frame.tree, agent, output_view.name);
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
    try beside_terminal.showOutput(&f.frame);
    try f.step();
    try testing.expectEqual(before, leaves(tree));
    const output = try tabOf(tree, output_view.name);
    try testing.expectEqual(output, output.panel.selected_tab);
    try testing.expectEqual(large, tree.focused);
    try testing.expectEqual(terminal, large.selected_tab);

    // of two Output tabs, the one that covers nothing
    const second = try tree.newTab(large, terminal, output_view.name);
    tree.focusTab(output.panel, null);
    try beside_terminal.showOutput(&f.frame);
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
    try beside_terminal.showOutput(&f.frame);
    try f.step();
    try testing.expectEqual(before, leaves(tree));
    const output = try tabOf(tree, output_view.name);
    try testing.expectEqual(terminal.panel, output.panel);
    try testing.expectEqual(output, output.panel.selected_tab);
    try testing.expectEqual(large, tree.focused);
}

test "ide tests view: a run of the tests goes beside a terminal with the focus, where Output goes too" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try broken.makeBroken(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    f.frame.io = io;
    const tree = f.frame.tree;
    try f.frame.queue.push("open_project", .{ .string = try arena.allocator().print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    const terminal = try openOver(&f, terminal_view.name);
    const before = leaves(tree);

    // in Output's panel, which is the terminal's
    try f.frame.queue.push("list_tests", .{});
    try f.step();
    try testing.expectEqualStrings("Listing the tests", f.frame.status);
    try expectBeside(tree, terminal, tests_view.name);
    try testing.expectEqual(before + 1, leaves(tree));
    try f.typeText("x");
    try testing.expectEqualStrings("x", fake.written.items);

    // a build's Output joins it, and the next run of the tests uses it again
    const tests = try tabOf(tree, tests_view.name);
    const output = try tabOf(tree, output_view.name);
    try testing.expectEqual(terminal.panel, output.panel);
    try beside_terminal.showOutput(&f.frame);
    try testing.expectEqual(tests.panel, output.panel);
    try testing.expectEqual(output, output.panel.selected_tab);
    try testing.expectEqual(terminal, terminal.panel.selected_tab);
    try testing.expectEqual(terminal.panel, tree.focused);
    try f.frame.queue.push("run_tests", .{});
    try f.step();
    try testing.expectEqual(before + 1, leaves(tree));
    try testing.expectEqual(tests, tests.panel.selected_tab);
    try testing.expectEqual(terminal.panel, tree.focused);
    try stopBuild(io, &f);
}

test "ide tests view: in another panel than the terminal's it is selected there, or made beside Output" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const tree = f.frame.tree;
    const large = tree.focused;
    const agent = try tree.openTab(large, agent_view.name);
    try f.step();
    const before = leaves(tree);
    try beside_terminal.showTests(&f.frame);
    const tests = try tabOf(tree, tests_view.name);
    const output = try tabOf(tree, output_view.name);
    try testing.expectEqual(output.panel, tests.panel);
    try testing.expectEqual(tests, tests.panel.selected_tab);
    tree.focusTab(output.panel, output);
    try beside_terminal.showTests(&f.frame);
    try f.step();
    try testing.expectEqual(tests, tests.panel.selected_tab);
    try testing.expectEqual(tests, try tabOf(tree, tests_view.name));
    try testing.expectEqual(before, leaves(tree));
    try testing.expectEqual(large, tree.focused);
    try testing.expectEqual(agent, large.selected_tab);
}

test "ide tests view: with the focus elsewhere it takes it, over a terminal too" {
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
    try beside_terminal.showTests(&f.frame);
    try f.step();
    const tests = try tabOf(tree, tests_view.name);
    try testing.expectEqual(terminal.panel, tests.panel);
    try testing.expectEqual(tests, tests.panel.selected_tab);
    try testing.expectEqual(tests.panel, tree.focused);
    try testing.expectEqual(before, leaves(tree));
}

test "ide find results: Find in Files goes beside a terminal with the focus, and takes it for its query" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const tree = f.frame.tree;
    const terminal = try openOver(&f, terminal_view.name);
    const before = leaves(tree);
    try f.frame.queue.push("find_in_files", .{});
    try f.step();
    const found = try tabOf(tree, find_view.name);
    try testing.expectEqual(found.panel, tree.focused);
    try testing.expectEqual(terminal, terminal.panel.selected_tab);
    try f.typeText("needle");
    try testing.expectEqualStrings("", fake.written.items);
    tree.focusPanel(terminal.panel);
    try expectBeside(tree, terminal, find_view.name);

    // Output and Tests join it
    try beside_terminal.showOutput(&f.frame);
    try beside_terminal.showTests(&f.frame);
    try testing.expectEqual(before + 1, leaves(tree));
    try testing.expectEqual(@as(usize, 3), found.panel.tabs.items.len);
    try testing.expectEqual(terminal.panel, tree.focused);
}

test "ide find results: with no tab yet, one is made beside Output, not over a terminal" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const tree = f.frame.tree;
    tree.closeTab(try tabOf(tree, find_view.name));
    tree.closeTab(try tabOf(tree, tests_view.name));
    const terminal = try openOver(&f, terminal_view.name);
    try f.frame.queue.push("find_in_files", .{});
    try f.step();
    try testing.expectEqual(terminal.panel.next, tree.focused);
    try testing.expectEqual(tree.focused, (try tabOf(tree, find_view.name)).panel);
    try testing.expectEqual(terminal, terminal.panel.selected_tab);
    tree.focusPanel(terminal.panel);
    try beside_terminal.showTests(&f.frame);
    try testing.expectEqual(terminal.panel.next, (try tabOf(tree, tests_view.name)).panel);
}
