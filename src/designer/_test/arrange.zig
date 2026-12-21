const std = @import("std");

const arrange = @import("../arrange.zig");
const geometry = @import("../geometry.zig");

const Rect = geometry.Rect;
const gpa = std.testing.allocator;

test "each edge lines up with the one aligned to, and sizes stay" {
    const to: Rect = .{ .x = 100, .y = 50, .width = 80, .height = 30 };
    const r: Rect = .{ .x = 10, .y = 10, .width = 40, .height = 20 };
    try std.testing.expectEqual(Rect{ .x = 100, .y = 10, .width = 40, .height = 20 }, arrange.aligned(r, to, .lefts));
    try std.testing.expectEqual(Rect{ .x = 120, .y = 10, .width = 40, .height = 20 }, arrange.aligned(r, to, .centers));
    try std.testing.expectEqual(Rect{ .x = 140, .y = 10, .width = 40, .height = 20 }, arrange.aligned(r, to, .rights));
    try std.testing.expectEqual(Rect{ .x = 10, .y = 50, .width = 40, .height = 20 }, arrange.aligned(r, to, .tops));
    try std.testing.expectEqual(Rect{ .x = 10, .y = 55, .width = 40, .height = 20 }, arrange.aligned(r, to, .middles));
    try std.testing.expectEqual(Rect{ .x = 10, .y = 60, .width = 40, .height = 20 }, arrange.aligned(r, to, .bottoms));
    // the one aligned to stays where it is
    for ([_]arrange.Edge{ .lefts, .centers, .rights, .tops, .middles, .bottoms }) |edge| {
        try std.testing.expectEqual(to, arrange.aligned(to, to, edge));
    }
}

test "spacing across keeps the outer two and evens the gaps, whatever the order given" {
    var rects = [_]Rect{
        .{ .x = 200, .y = 0, .width = 20, .height = 10 },
        .{ .x = 0, .y = 30, .width = 40, .height = 10 },
        .{ .x = 50, .y = 60, .width = 30, .height = 10 },
        .{ .x = 60, .y = 90, .width = 10, .height = 10 },
    };
    try arrange.space(gpa, &rects, .across);
    // from 0 to 220, 100 of controls: three gaps of 40
    try std.testing.expectEqual(0, rects[1].x);
    try std.testing.expectEqual(80, rects[2].x);
    try std.testing.expectEqual(150, rects[3].x);
    try std.testing.expectEqual(200, rects[0].x);
    // nothing moves down
    try std.testing.expectEqual(0, rects[0].y);
    try std.testing.expectEqual(90, rects[3].y);
}

test "spacing down, with a gap that does not divide evenly" {
    var rects = [_]Rect{
        .{ .x = 0, .y = 0, .width = 10, .height = 10 },
        .{ .x = 0, .y = 11, .width = 10, .height = 10 },
        .{ .x = 0, .y = 41, .width = 10, .height = 10 },
    };
    try arrange.space(gpa, &rects, .down);
    // 51 high, 30 of controls: gaps of 10 and 11
    try std.testing.expectEqual(0, rects[0].y);
    try std.testing.expectEqual(20, rects[1].y);
    try std.testing.expectEqual(41, rects[2].y);
}

test "fewer than three are not spaced" {
    var rects = [_]Rect{
        .{ .x = 0, .y = 0, .width = 10, .height = 10 },
        .{ .x = 50, .y = 0, .width = 10, .height = 10 },
    };
    const before = rects;
    try arrange.space(gpa, &rects, .across);
    try std.testing.expectEqualSlices(Rect, &before, &rects);
}
