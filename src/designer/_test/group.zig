const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const arrange = @import("../arrange.zig");
const Tied = @import("tied.zig").Tied;

const gpa = std.testing.allocator;

// three buttons of different sizes, not in a line
const three: Form = .{ .title = "Main", .controls = &.{
    .{ .kind = .button, .name = "a", .x = 8, .y = 8, .width = 80, .height = 24 },
    .{ .kind = .button, .name = "b", .x = 120, .y = 40, .width = 40, .height = 32 },
    .{ .kind = .button, .name = "c", .x = 60, .y = 100, .width = 60, .height = 20 },
} };

fn expectSelection(session: *const Session, expected: []const usize) !void {
    try std.testing.expectEqualSlices(usize, expected, session.selection.items.items);
}

fn expectPlace(session: *const Session, index: usize, x: i16, y: i16) !void {
    try std.testing.expectEqual(x, session.controls.items[index].x);
    try std.testing.expectEqual(y, session.controls.items[index].y);
}

// undoes the step just made and checks that the form and the selection
// are as before it, then makes it again
fn expectUndone(session: *Session, selection: []const usize) !void {
    try std.testing.expect(try session.undo());
    for (three.controls, session.controls.items) |a, b| try std.testing.expectEqual(Session.rect(&a), Session.rect(&b));
    try expectSelection(session, selection);
    try std.testing.expect(!session.dirty());
    try std.testing.expect(try session.redo());
    try expectSelection(session, selection);
    try std.testing.expect(!try session.redo());
}

test "a rubber band selects what it touches, the topmost as the primary" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    try session.selectTouching(.{ .x = 100, .y = 30, .width = 30, .height = 80 }, false);
    try expectSelection(session, &.{ 1, 2 });
    try std.testing.expectEqual(2, session.primary());
    // a new band replaces the selection, unless it adds to it
    try session.selectTouching(.{ .x = 0, .y = 0, .width = 10, .height = 10 }, false);
    try expectSelection(session, &.{0});
    try session.selectTouching(.{ .x = 100, .y = 30, .width = 30, .height = 80 }, true);
    try expectSelection(session, &.{ 0, 1, 2 });
    // a band over nothing selects nothing
    try session.selectTouching(.{ .x = 300, .y = 300, .width = 10, .height = 10 }, false);
    try expectSelection(session, &.{});
    try session.selectAll();
    try expectSelection(session, &.{ 0, 1, 2 });
    session.selectNone();
    try std.testing.expectEqual(null, session.primary());
    // selecting is no change of the form
    try std.testing.expect(!session.canUndo());
}

test "the selected controls move together, and a drag is one step" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(0, false);
    _ = try session.click(2, true);
    try session.moveSelected(4, -4);
    try expectPlace(session, 0, 12, 4);
    try expectPlace(session, 1, 120, 40);
    try expectPlace(session, 2, 64, 96);
    try expectUndone(session, &.{ 0, 2 });
    try std.testing.expect(try session.undo());

    // a drag: one move per move of the mouse
    try session.begin();
    var step: i32 = 0;
    while (step < 5) : (step += 1) try session.dragSelected(4 * (step + 1), 0, .with);
    try session.end();
    try expectPlace(session, 0, 28, 8);
    try expectPlace(session, 2, 80, 100);
    try expectUndone(session, &.{ 0, 2 });
}

test "removing takes every selected control, and undo brings them back selected" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(2, false);
    _ = try session.click(0, true);
    try session.removeSelected(.stay);
    try std.testing.expectEqual(1, session.controls.items.len);
    try std.testing.expectEqualStrings("b", session.controls.items[0].name);
    try expectSelection(session, &.{});
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(3, session.controls.items.len);
    // the whole selection, with its primary
    try expectSelection(session, &.{ 2, 0 });
    try std.testing.expect(try session.redo());
    try expectSelection(session, &.{});
}

test "alignment needs two, follows the primary, and is one step" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(1, false);
    try std.testing.expect(!session.canAlign());
    try session.alignSelected(.lefts);
    try std.testing.expect(!session.canUndo());

    // b is the primary
    _ = try session.click(0, true);
    _ = try session.click(2, true);
    _ = try session.click(1, false);
    try std.testing.expect(session.canAlign());
    const expected = [_]struct { edge: arrange.Edge, x: [3]i16, y: [3]i16 }{
        .{ .edge = .lefts, .x = .{ 120, 120, 120 }, .y = .{ 8, 40, 100 } },
        .{ .edge = .centers, .x = .{ 100, 120, 110 }, .y = .{ 8, 40, 100 } },
        .{ .edge = .rights, .x = .{ 80, 120, 100 }, .y = .{ 8, 40, 100 } },
        .{ .edge = .tops, .x = .{ 8, 120, 60 }, .y = .{ 40, 40, 40 } },
        .{ .edge = .middles, .x = .{ 8, 120, 60 }, .y = .{ 44, 40, 46 } },
        .{ .edge = .bottoms, .x = .{ 8, 120, 60 }, .y = .{ 48, 40, 52 } },
    };
    for (expected) |e| {
        try session.alignSelected(e.edge);
        for (0..3) |i| try expectPlace(session, i, e.x[i], e.y[i]);
        try expectUndone(session, &.{ 0, 2, 1 });
        try std.testing.expect(try session.undo());
    }
}

test "spacing needs three, and is one step" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &three);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(0, false);
    _ = try session.click(1, true);
    try std.testing.expect(session.canAlign());
    try std.testing.expect(!session.canSpace());
    try session.spaceSelected(.across);
    try std.testing.expect(!session.canUndo());

    _ = try session.click(2, true);
    try std.testing.expect(session.canSpace());
    // across: a at 8 to b's right at 160, 180 of controls; the gaps are -14 each
    try session.spaceSelected(.across);
    try expectPlace(session, 0, 8, 8);
    try expectPlace(session, 2, 74, 100);
    try expectPlace(session, 1, 120, 40);
    try expectUndone(session, &.{ 0, 1, 2 });
    try std.testing.expect(try session.undo());

    // down: a at 8 to c's bottom at 120, 76 of controls; gaps of 18
    try session.selectAll();
    try session.spaceSelected(.down);
    try expectPlace(session, 0, 8, 8);
    try expectPlace(session, 1, 120, 50);
    try expectPlace(session, 2, 60, 100);
    try expectUndone(session, &.{ 0, 1, 2 });
}
