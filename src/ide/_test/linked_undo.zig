//! Tests: undo in a text tab of a C form's file asks, inside the window,
//! whether the other file's half of a designer step goes too: Yes undoes
//! both, Escape is No and the file alone (#146); the Undo Tree view shows
//! the designer's tree when a designer tab had the focus last, and its rows
//! go to the designer's states.

const std = @import("std");
const design_commands_test = @import("design_commands.zig");
const undo_tree_view = @import("../undo_tree_view.zig");
const Panel = @import("../../ui/panels/Panel.zig");
const Tree = @import("../../ui/panels/Tree.zig");

const testing = std.testing;
const Opened = design_commands_test.Opened;
const Tab = Panel.Tab;

test "ide linked undo: a text tab's undo of a linked step asks about the other file" {
    var o: Opened = undefined;
    try o.init("l.form.c");
    defer o.deinit();
    const link = if (o.d.session.link) |*l| l else return error.TestUnexpectedResult;
    const source = link.buffers[0] orelse return error.TestUnexpectedResult;
    const header = link.buffers[1] orelse return error.TestUnexpectedResult;
    const opened = .{ source.history.currentId(), header.history.currentId() };
    _ = try o.d.session.add(.label, 40, 20);
    const made = .{ source.history.currentId(), header.history.currentId() };
    try testing.expect(made[0] != opened[0] and made[1] != opened[1]);

    try o.run("view_code");
    for (0..2) |_| try o.f.step();
    try o.run("undo");
    try testing.expect(o.f.frame.link_asked != null);
    try testing.expectEqual(made[0], source.history.currentId());
    try o.f.step();
    try testing.expect(o.f.frame.panel_frame.query_open);
    try o.f.click(.left, "Yes###popup_yes");
    try testing.expectEqual(null, o.f.frame.link_asked);
    try testing.expectEqual(opened[0], source.history.currentId());
    try testing.expectEqual(opened[1], header.history.currentId());

    // redo asks too, and Escape redoes this file alone
    try o.run("redo");
    try o.f.step();
    try o.f.popupKey(.esc);
    try testing.expectEqual(null, o.f.frame.link_asked);
    try testing.expectEqual(made[0], source.history.currentId());
    try testing.expectEqual(opened[1], header.history.currentId());
    try o.f.step();
    try testing.expect(!o.f.frame.panel_frame.query_open);

    // the header's half is undone already, so nothing is asked
    try o.run("undo");
    try testing.expectEqual(null, o.f.frame.link_asked);
    try testing.expectEqual(opened[0], source.history.currentId());
}

test "ide linked undo: the Undo Tree view shows the designer's tree, and its rows go there" {
    var o: Opened = undefined;
    try o.init("t.form.c");
    defer o.deinit();
    _ = try o.d.session.add(.label, 40, 20);
    _ = try o.d.session.add(.button, 40, 80);
    try testing.expect(o.f.frame.undo_tree_design);
    try o.f.frame.queue.push(undo_tree_view.name, .{ .panel = o.tab.panel.id });
    for (0..3) |_| try o.f.step();
    try o.f.frame.queue.push(undo_tree_view.specs[1].name, .{ .tab = o.tab.id, .string = "1" });
    try o.f.step();
    try testing.expectEqual(1, o.d.session.controls.items.len);
    try o.f.frame.queue.push(undo_tree_view.specs[1].name, .{ .tab = o.tab.id, .string = "0" });
    try o.f.step();
    try testing.expectEqual(0, o.d.session.controls.items.len);

    // the newest state is the first row
    const view = viewTab(o.f.frame.tree) orelse return error.TestUnexpectedResult;
    const key = try o.arena.allocator().print("##state_{d}_0", .{view.id});
    try o.f.click(.left, key);
    try testing.expectEqual(2, o.d.session.controls.items.len);
}

/// The Undo Tree tab, wherever it opened.
fn viewTab(tree: *const Tree) ?*Tab {
    var it: ?*Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) {
        for (p.tabs.items) |t| if (std.mem.eql(u8, t.view, undo_tree_view.name)) return t;
    }
    return null;
}
