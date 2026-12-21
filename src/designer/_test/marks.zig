const std = @import("std");

const geometry = @import("../geometry.zig");
const marks = @import("../marks.zig");

const Rect = geometry.Rect;

test "a length is scaled to the DPI, rounded half away from zero" {
    try std.testing.expectEqual(10, geometry.scale(10, 96));
    try std.testing.expectEqual(15, geometry.scale(10, 144));
    try std.testing.expectEqual(4, geometry.scale(3, 120));
    try std.testing.expectEqual(-4, geometry.scale(-3, 120));
    try std.testing.expectEqual(0, geometry.scale(0, 192));
}

test "the frame stands two pixels off the control and the handles clear of it" {
    const m = marks.of(.{ .x = 10, .y = 10, .width = 20, .height = 10 }, 96);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 24, .height = 14 }, m.frame);
    // the handles are in `geometry.handles`' order: n first, se fourth
    try std.testing.expectEqual(Rect{ .x = 17, .y = 3, .width = 7, .height = 7 }, m.handles[0]);
    try std.testing.expectEqual(Rect{ .x = 30, .y = 20, .width = 7, .height = 7 }, m.handles[3]);
    const lines = marks.edges(m.frame);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 21, .width = 24, .height = 1 }, lines[1]);
    try std.testing.expectEqual(Rect{ .x = 31, .y = 8, .width = 1, .height = 14 }, lines[3]);
}

test "at twice the DPI the handles grow and keep their distance" {
    const m = marks.of(.{ .x = 10, .y = 10, .width = 20, .height = 10 }, 192);
    try std.testing.expectEqual(Rect{ .x = 18, .y = 18, .width = 44, .height = 24 }, m.frame);
    try std.testing.expectEqual(13, m.handles[3].width);
}
