//! Tests: a stop's source opens where the reference's rule says and takes
//! the focus, but a terminal or an agent's tab keeps it, and the source's
//! tab pulses until the user goes to it (#724). The stops are made up.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const text_view = @import("../../text_view.zig");
const terminal_view = @import("../../terminal_view.zig");
const agent_view = @import("../../agents/acp/view.zig");
const Fake = @import("../../_test/fake_pty.zig").Fake;
const Panel = @import("../../../ui/panels/Panel.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn open(f: *Fixture, fake: *Fake) !void {
    try f.init();
    f.h.size = .{ .x = 1000, .y = 700 };
    f.frame.terminals.starter = .{ .ctx = fake, .start = Fake.start };
    f.frame.terminals.profiles.setHost("packaged");
}

/// A stop at `line` of `file`, as the engine's place found makes one.
fn stop(f: *Fixture, file: []const u8, line: u32) !void {
    if (f.frame.documents.find(file) == null) _ = try f.frame.documents.adopt(file, try testing.allocator.dupe(u8, "int a;\nint b;\nint c;\n"));
    const d = &f.frame.debugger;
    d.stopped = .{ .thread = .{ .index = 1, .gen = 1 }, .process = .{ .index = 2, .gen = 1 }, .vaddr = 0, .place = .{ .file = file, .line = line } };
    d.place_new = true;
    try f.step();
    d.stopped = null;
    try f.step();
}

fn focusedView(f: *Fixture) []const u8 {
    return (f.frame.tree.focused.selected_tab orelse return "").view;
}

fn sourceTab(f: *Fixture, file: []const u8) !*Panel.Tab {
    var it: ?*Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, text_view.name) and std.mem.eql(u8, t.expr, file)) return t;
    };
    return error.TestUnexpectedResult;
}

fn cursorLine(f: *Fixture, file: []const u8) !u64 {
    const d = f.frame.documents.find(file) orelse return error.TestUnexpectedResult;
    return d.buf.lineOf(d.buf.selections.items[0].cursor);
}

test "ide debugger: a stop's source takes the focus from what is no terminal" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    try f.step();
    try stop(&f, "one.c", 2);
    try testing.expectEqualStrings(text_view.name, focusedView(&f));
    try testing.expectEqual(@as(Panel.Id, 0), f.frame.panel_frame.attention.tab);
}

test "ide debugger: a terminal keeps the focus in its panel, the source's tab behind it pulsing" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const tree = f.frame.tree;
    const large = tree.focused;
    _ = try tree.openTab(large, terminal_view.name);
    try f.step();
    try stop(&f, "one.c", 2);
    try testing.expectEqualStrings(terminal_view.name, focusedView(&f));
    const one = try sourceTab(&f, "one.c");
    try testing.expectEqual(large, one.panel);
    try testing.expectEqual(one.id, f.frame.panel_frame.attention.tab);
    try testing.expect(f.frame.panel_frame.attention.drawn and f.frame.redraw_in_us != null);
    // what is typed still goes to the shell
    try f.typeText("x");
    try testing.expectEqualStrings("x", fake.written.items);

    // another file's stop: its tab is the one that waits
    try stop(&f, "two.c", 3);
    const two = try sourceTab(&f, "two.c");
    try testing.expectEqual(two.id, f.frame.panel_frame.attention.tab);
    // the tab gone to: at the stop's line, and no longer pulsing
    try f.frame.queue.push("focus_tab", .{ .panel = large.id, .tab = two.id });
    try f.step();
    try f.step();
    try testing.expectEqual(@as(u64, 2), try cursorLine(&f, "two.c"));
    try testing.expectEqual(@as(Panel.Id, 0), f.frame.panel_frame.attention.tab);
    try testing.expect(!f.frame.panel_frame.attention.drawn);
}

test "ide debugger: an agent's tab keeps the focus while the source opens in a panel to the side" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try open(&f, &fake);
    defer f.deinit();
    const tree = f.frame.tree;
    const large = tree.focused;
    try stop(&f, "one.c", 1);
    const side = (large.next orelse return error.TestUnexpectedResult).firstLeaf();
    _ = try tree.openTab(side, agent_view.name);
    tree.focusPanel(side);
    try f.step();
    try stop(&f, "two.c", 2);
    try testing.expectEqual(side, tree.focused);
    try testing.expectEqualStrings(agent_view.name, focusedView(&f));
    const two = try sourceTab(&f, "two.c");
    try testing.expectEqual(large, two.panel);
    try testing.expectEqual(two, large.selected_tab);
    try testing.expectEqual(two.id, f.frame.panel_frame.attention.tab);
    // its panel gone to
    try f.frame.queue.push("focus_panel", .{ .panel = large.id });
    try f.step();
    try testing.expectEqual(@as(Panel.Id, 0), f.frame.panel_frame.attention.tab);
}
