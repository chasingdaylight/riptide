//! Tests: a status bar keeps along the bottom of the form, across it

const std = @import("std");

const Session = @import("../Session.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;

test "status bar: added, moved or sized, it stays along the bottom" {
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{ .width = 300, .height = 200 });
    defer tied.deinit();
    const session = &tied.session;
    const i = try session.add(.statusbar, 40, 40);
    const bar = &session.controls.items[i];
    try testing.expectEqual(.{ 0, 178, 300, 22 }, .{ bar.x, bar.y, bar.width, bar.height });
    try session.moveSelected(10, -50);
    try testing.expectEqual(.{ 0, 178 }, .{ session.controls.items[i].x, session.controls.items[i].y });
    try session.resizeForm(400, 250);
    const now = &session.controls.items[i];
    try testing.expectEqual(.{ 0, 228, 400, 22 }, .{ now.x, now.y, now.width, now.height });
    try testing.expect(try session.undo());
    try testing.expectEqual(178, session.controls.items[i].y);
}
