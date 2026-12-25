//! Tests: anchors and docks set from the properties; a docked control
//! stays where docking puts it at the form's size

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const kinds = @import("../../form/kinds.zig");
const properties = @import("../properties.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;

fn place(session: *const Session, i: usize) [4]i32 {
    const c = &session.controls.items[i];
    return .{ c.x, c.y, c.width, c.height };
}

test "docking: docked controls take the form's edges, above a status bar, and stay there" {
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{ .width = 300, .height = 200 });
    defer tied.deinit();
    const session = &tied.session;
    const bar = try session.add(.statusbar, 0, 0);
    const top = try session.add(.label, 40, 40);
    const fill = try session.add(.listbox, 60, 60);
    try session.setDock(top, .top);
    try testing.expectEqual([4]i32{ 0, 0, 300, 20 }, place(session, top));
    try session.setDock(fill, .fill);
    try testing.expectEqual([4]i32{ 0, 20, 300, 158 }, place(session, fill));
    // moved, it goes back; the form resized, it follows
    try session.place(fill, .{ .x = 5, .y = 5, .width = 50, .height = 50 });
    try testing.expectEqual([4]i32{ 0, 20, 300, 158 }, place(session, fill));
    try session.resizeForm(400, 250);
    try testing.expectEqual([4]i32{ 0, 20, 400, 208 }, place(session, fill));
    // a top-docked control keeps the height it is given
    try session.place(top, .{ .x = 0, .y = 0, .width = 1, .height = 30 });
    try testing.expectEqual([4]i32{ 0, 0, 400, 30 }, place(session, top));
    try testing.expectEqual([4]i32{ 0, 30, 400, 198 }, place(session, fill));
    // undocked, it stays where it was
    try session.setDock(fill, .none);
    try testing.expectEqual([4]i32{ 0, 30, 400, 198 }, place(session, fill));
    try testing.expect(try session.undo());
    try testing.expectEqual(.fill, session.controls.items[fill].dock);
    try testing.expectError(error.PlacesItself, session.setDock(bar, .top));
    try testing.expectError(error.PlacesItself, session.setAnchor(bar, .{ .right = true }));
}

test "docking: a form read with a docked control shows it docked" {
    const form: Form = .{ .width = 200, .height = 100, .controls = &.{
        .{ .kind = .listbox, .name = "list", .x = 7, .y = 7, .width = 50, .height = 50, .dock = .right },
    } };
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &form);
    defer tied.deinit();
    const session = &tied.session;
    try testing.expectEqual([4]i32{ 150, 0, 50, 100 }, place(session, 0));
    try testing.expect(!session.dirty());
}

test "properties: anchor sides and dock of the primary control" {
    var session: Session = try .init(testing.allocator, &.{});
    defer session.deinit();
    try testing.expect(properties.anchorSides(&session) == null);
    try testing.expect(properties.dock(&session) == null);
    _ = try session.add(.button, 10, 10);
    const sides = properties.anchorSides(&session) orelse return error.TestUnexpectedResult;
    try testing.expect(sides.left and sides.top and !sides.right and !sides.bottom);
    // right and bottom, as Windows Forms writes them
    try properties.setAnchorSide(&session, .right, true);
    try properties.setAnchorSide(&session, .left, false);
    try properties.setAnchorSide(&session, .bottom, true);
    try properties.setAnchorSide(&session, .top, false);
    try testing.expectEqual(kinds.Anchor{ .right = true, .bottom = true }, session.controls.items[0].anchor);
    // no side at all: kept in proportion
    try properties.setAnchorSide(&session, .right, false);
    try properties.setAnchorSide(&session, .bottom, false);
    try testing.expectEqual(kinds.Anchor{ .none = true }, session.controls.items[0].anchor);
    try properties.setDock(&session, .bottom);
    try testing.expectEqual(.bottom, properties.dock(&session) orelse return error.TestUnexpectedResult);
    _ = try session.add(.statusbar, 0, 0);
    try testing.expect(properties.anchorSides(&session) == null);
}
