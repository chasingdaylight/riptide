//! Tests: tabs dragged within a bar, to another panel, and onto the drop
//! sites that split panels, in the frame of `frame.zig`'s fixture.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const harness = @import("../../core/_test/harness.zig");
const frame_test = @import("frame.zig");
const Panel = @import("../Panel.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const PointF32 = core.PointF32;
const Tab = Panel.Tab;

/// Presses `tab` and drags it 20 pixels, enough to begin dragging it, and
/// builds a frame with the drag on.
fn grab(f: *Fixture, tab: *Tab) !void {
    for (0..6) |_| try f.step();
    const p = (try f.box("tab_{d}", .{tab.id})).rect.center();
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.moveMouse(p.x, p.y + 20);
    try f.step();
    try testing.expect(f.frame.drag.isTab(tab.id));
    try f.step();
}

/// Moves the dragged tab to `p` and lets the sites there settle.
fn hover(f: *Fixture, p: PointF32) !void {
    try f.h.moveMouse(p.x, p.y);
    for (0..3) |_| try f.step();
}

fn drop(f: *Fixture) !void {
    try f.h.release(.left);
    try f.step();
    try testing.expect(!f.frame.drag.isActive());
}

/// The drop site `name`, keyed without a seed.
fn site(f: *Fixture, comptime fmt: []const u8, args: anytype) !*core.Box {
    var buf: [64]u8 = undefined;
    const name = try std.mem.print(&buf, fmt, args);
    return f.h.state.boxFromKey(.fromString(.zero, name)) orelse error.TestUnexpectedResult;
}

/// Moves the dragged tab into `panel`, then onto its site `name`.
fn hoverSite(f: *Fixture, panel: *const Panel, comptime fmt: []const u8, args: anytype) !void {
    try hover(f, (try f.box("panel_box_{d}", .{panel.id})).rect.center());
    try hover(f, (try site(f, fmt, args)).rect.center());
    try testing.expect((try site(f, fmt, args)).key.eql(f.h.state.dropHotKey()));
}

fn ids(panel: *const Panel, buf: []Panel.Id) []Panel.Id {
    for (panel.tabs.items, buf[0..panel.tabs.items.len]) |t, *id| id.* = t.id;
    return buf[0..panel.tabs.items.len];
}

test "drag: a tab dropped in another panel's middle joins its tabs" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const a = f.left.tabs.items[0];
    const b = f.left.tabs.items[1];
    const c = f.right.tabs.items[0];
    try grab(&f, a);
    // the tab dragged is hollow; a tooltip shows its title
    try testing.expect((try f.box("tab_{d}", .{a.id})).first == null);
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findString(root, "Alpha") != null);
    try hoverSite(&f, f.right, "drop_split_center_{d}", .{f.right.id});
    try drop(&f);
    var buf: [4]Panel.Id = undefined;
    try testing.expectEqualSlices(Panel.Id, &.{ c.id, a.id }, ids(f.right, &buf));
    try testing.expectEqual(a, f.right.selected_tab);
    try testing.expectEqual(f.right, f.tree.focused);
    try testing.expectEqualSlices(Panel.Id, &.{b.id}, ids(f.left, &buf));
}

test "drag: a tab dropped on a bar goes to the nearest place there" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const a = f.left.tabs.items[0];
    const b = f.left.tabs.items[1];
    try grab(&f, a);
    // after b: the end of b, on the bar's lower edge
    const bar = (try f.box("tab_bar_{d}", .{f.left.id})).rect;
    const end_b = (try f.box("tab_column_{d}", .{b.id})).rect.max.x;
    try hover(&f, .{ .x = end_b, .y = bar.max.y - 2 });
    try drop(&f);
    var buf: [4]Panel.Id = undefined;
    try testing.expectEqualSlices(Panel.Id, &.{ b.id, a.id }, ids(f.left, &buf));
    // dropped where it was, it stays
    try grab(&f, a);
    try hover(&f, .{ .x = (try f.box("tab_column_{d}", .{a.id})).rect.max.x, .y = bar.max.y - 2 });
    try drop(&f);
    try testing.expectEqualSlices(Panel.Id, &.{ b.id, a.id }, ids(f.left, &buf));
}

test "drag: a split site splits its panel and the emptied panel closes" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const c = f.right.tabs.items[0];
    const right_id = f.right.id;
    try grab(&f, c);
    try hoverSite(&f, f.left, "drop_split_down_{d}", .{f.left.id});
    try drop(&f);
    try testing.expect(f.tree.panelFromId(right_id) == null);
    const parent = c.panel.parent orelse return error.TestUnexpectedResult;
    try testing.expectEqual(parent, f.tree.root);
    try testing.expectEqual(.y, parent.split_axis);
    try testing.expectEqual(f.left, parent.first);
    try testing.expectEqual(c.panel, parent.last);
    try testing.expectEqual(c.panel, f.tree.focused);
}

test "drag: a site at a boundary splits there, one at the root's end across it" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const b = f.left.tabs.items[1];
    try grab(&f, b);
    try hover(&f, (try site(&f, "drop_boundary_{d}_{d}", .{ f.tree.root.id, f.right.id })).rect.center());
    try drop(&f);
    try testing.expectEqual(@as(u64, 3), f.tree.root.child_count);
    try testing.expectEqual(b.panel, f.left.next);

    const a = f.left.tabs.items[0];
    try grab(&f, a);
    try hover(&f, (try site(&f, "root_extra_split_min", .{})).rect.center());
    try drop(&f);
    try testing.expectEqual(.y, f.tree.root.split_axis);
    try testing.expectEqual(a.panel, f.tree.root.first);
}

test "drag: the cancel action stops a drag" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const a = f.left.tabs.items[0];
    try grab(&f, a);
    try hoverSite(&f, f.right, "drop_split_center_{d}", .{f.right.id});
    try f.h.push(.{ .kind = .press, .slot = .cancel });
    try f.step();
    try testing.expect(!f.frame.drag.isActive());
    try f.h.release(.left);
    try f.step();
    try testing.expectEqual(f.left, a.panel);
}
