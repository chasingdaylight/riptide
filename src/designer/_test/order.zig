const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const order = @import("../order.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;
const gpa = testing.allocator;

fn expectMoved(want: []const usize, len: usize, picked: []const usize, how: order.Move) !void {
    const got = try order.moved(gpa, len, picked, how);
    defer gpa.free(got);
    try testing.expectEqualSlices(usize, want, got);
}

fn expectNumbered(want: []const usize, len: usize, index: usize, next: usize) !void {
    const got = try order.numbered(gpa, len, index, next);
    defer gpa.free(got);
    try testing.expectEqualSlices(usize, want, got);
}

test "to the front and to the back, the picked keeping their own order" {
    try expectMoved(&.{ 0, 2, 4, 1, 3 }, 5, &.{ 3, 1 }, .front);
    try expectMoved(&.{ 1, 3, 0, 2, 4 }, 5, &.{ 3, 1 }, .back);
    try expectMoved(&.{ 0, 1, 2 }, 3, &.{2}, .front);
    try expectMoved(&.{ 0, 1, 2 }, 3, &.{}, .back);
}

test "one place forward or backward, past the next control not picked" {
    try expectMoved(&.{ 0, 2, 1, 3 }, 4, &.{1}, .forward);
    try expectMoved(&.{ 2, 0, 1, 3 }, 4, &.{ 0, 1 }, .forward);
    try expectMoved(&.{ 1, 0, 2 }, 3, &.{ 0, 2 }, .forward);
    try expectMoved(&.{ 1, 0, 2, 3 }, 4, &.{1}, .backward);
    try expectMoved(&.{ 1, 2, 0 }, 3, &.{ 1, 2 }, .backward);
    // at the end already, it stays
    try expectMoved(&.{ 0, 1, 2 }, 3, &.{0}, .backward);
}

test "renumbering by clicks puts each control clicked next" {
    // nothing numbered: the one clicked becomes the first
    try expectNumbered(&.{ 2, 0, 1, 3 }, 4, 2, 0);
    // two numbered: the one clicked comes third
    try expectNumbered(&.{ 0, 1, 3, 2 }, 4, 3, 2);
    // one numbered already becomes the last of the numbered
    try expectNumbered(&.{ 1, 0, 2, 3 }, 4, 0, 2);
    try expectNumbered(&.{ 0, 1, 2 }, 3, 1, 2);
    try expectNumbered(&.{ 0, 1, 2 }, 3, 2, 3);
}

const three: Form = .{ .controls = &.{
    .{ .id = 0, .kind = .label, .name = "a", .text = "A", .x = 0, .y = 0, .width = 40, .height = 20 },
    .{ .id = 1, .kind = .label, .name = "b", .text = "B", .x = 0, .y = 30, .width = 40, .height = 20 },
    .{ .id = 2, .kind = .label, .name = "c", .text = "C", .x = 0, .y = 60, .width = 40, .height = 20 },
} };

fn expectNames(session: *const Session, want: []const []const u8) !void {
    try testing.expectEqual(want.len, session.controls.items.len);
    for (want, session.controls.items) |name, control| try testing.expectEqualStrings(name, control.name);
}

test "restacking moves the selected controls as one step, still selected" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(0, false);
    try session.restack(.front);
    try expectNames(session, &.{ "b", "c", "a" });
    try testing.expectEqual(2, session.primary());
    try session.restack(.backward);
    try expectNames(session, &.{ "b", "a", "c" });
    try testing.expectEqual(1, session.primary());
    try testing.expect(try session.undo());
    try expectNames(session, &.{ "b", "c", "a" });
    try testing.expect(try session.undo());
    try expectNames(session, &.{ "a", "b", "c" });
    try testing.expectEqual(0, session.primary());
    try testing.expect(!session.dirty());
}

test "an order that changes nothing is no step" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(2, false);
    try session.restack(.front);
    try testing.expect(!session.canUndo());
    try session.reorder(&.{ 0, 1, 2 });
    try testing.expect(!session.dirty());
}

test "a click in tab-order mode takes the number under it, else the control" {
    // the box of 10 is wider than that of 9
    try testing.expectEqual(13, order.numberBox(&three.controls[0], 9).width);
    try testing.expectEqual(20, order.numberBox(&three.controls[0], 10).width);
    try testing.expectEqual(1, order.numberAt(three.controls, &.{ 1, 2, 3 }, 2, 32));
    try testing.expectEqual(2, order.numberAt(three.controls, &.{ 1, 2, 3 }, 30, 75));
    try testing.expectEqual(null, order.numberAt(three.controls, &.{ 1, 2, 3 }, 100, 100));
    const stacked = [_]Form.Control{
        .{ .kind = .label, .name = "under", .x = 0, .y = 0, .width = 100, .height = 100 },
        .{ .kind = .label, .name = "over", .x = 20, .y = 20, .width = 40, .height = 40 },
    };
    // the number of the control beneath still shows, and is taken
    try testing.expectEqual(0, order.numberAt(&stacked, &.{ 1, 2 }, 2, 2));
    try testing.expectEqual(1, order.numberAt(&stacked, &.{ 1, 2 }, 50, 50));
    try testing.expectEqual(0, order.numberAt(&stacked, &.{ 1, 2 }, 80, 80));
    // a group box is under the controls it is drawn around
    var boxed = stacked;
    std.mem.swap(Form.Control, &boxed[0], &boxed[1]);
    boxed[1].kind = .groupbox;
    try testing.expectEqual(0, order.numberAt(&boxed, &.{ 1, 2 }, 50, 50));
}

test "numbering goes on until each control has a number, then starts over" {
    try testing.expectEqual(1, order.nextAfter(3, 2, 0));
    try testing.expectEqual(1, order.nextAfter(3, 0, 1));
    try testing.expectEqual(2, order.nextAfter(3, 2, 1));
    try testing.expectEqual(2, order.nextAfter(3, 1, 2));
    try testing.expectEqual(0, order.nextAfter(3, 2, 2));
}

fn expectTabOrder(session: *const Session, want: []const u32) !void {
    const got = try session.tabOrder(gpa);
    defer gpa.free(got);
    try testing.expectEqualSlices(u32, want, got);
}

test "restacking keeps the tab order, which the form then holds" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(0, false);
    try session.restack(.front);
    try expectNames(session, &.{ "b", "c", "a" });
    try expectTabOrder(session, &.{ 0, 1, 2 });
    try testing.expect(session.form.tab_order != null);
    try testing.expect(try session.undo());
    try testing.expectEqual(null, session.form.tab_order);
}

test "a tab order of its own, set as one step, follows controls added and removed" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    // the rows' order is no change
    try session.setTabOrder(&.{ 0, 1, 2 });
    try testing.expect(!session.canUndo());
    try testing.expectEqual(null, session.form.tab_order);
    try session.setTabOrder(&.{ 2, 0, 1 });
    try expectTabOrder(session, &.{ 2, 0, 1 });
    _ = try session.add(.button, 0, 90);
    try expectTabOrder(session, &.{ 2, 0, 1, 3 });
    _ = try session.click(0, false);
    try session.removeSelected(.stay);
    try expectTabOrder(session, &.{ 2, 1, 3 });
    try session.duplicateSelected();
    try session.selectAll();
    try session.paste(&.{session.controls.items[0]});
    try expectTabOrder(session, &.{ 2, 1, 3, 4 });
    try session.selectAll();
    try session.removeSelected(.stay);
    try testing.expectEqual(null, session.form.tab_order);
    try testing.expect(session.current().problem() == null);
    // each was a step
    for (0..4) |_| try testing.expect(try session.undo());
    try expectTabOrder(session, &.{ 2, 0, 1 });
    try testing.expect(try session.undo());
    try testing.expectEqual(null, session.form.tab_order);
}
