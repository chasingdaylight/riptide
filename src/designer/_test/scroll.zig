const std = @import("std");

const scroll = @import("../scroll.zig");

const testing = std.testing;

test "a view scrolls no further than its content" {
    try testing.expectEqual(0, scroll.limit(300, 500));
    try testing.expectEqual(200, scroll.limit(700, 500));
    try testing.expectEqual(0, scroll.clamp(-5, 700, 500));
    try testing.expectEqual(200, scroll.clamp(999, 700, 500));
    // content that fits does not scroll at all
    try testing.expectEqual(0, scroll.clamp(40, 300, 500));
}

test "a scroll bar's commands" {
    try testing.expectEqual(20, scroll.scrolled(0, 700, 500, 20, .{ .lines = 1 }));
    try testing.expectEqual(0, scroll.scrolled(10, 700, 500, 20, .{ .lines = -1 }));
    // a page keeps a line in view
    try testing.expectEqual(480, scroll.scrolled(0, 1000, 500, 20, .{ .pages = 1 }));
    try testing.expectEqual(500, scroll.scrolled(100, 1000, 500, 20, .{ .end = {} }));
    try testing.expectEqual(0, scroll.scrolled(100, 1000, 500, 20, .{ .start = {} }));
    try testing.expectEqual(333, scroll.scrolled(100, 1000, 500, 20, .{ .to = 333 }));
    try testing.expectEqual(500, scroll.scrolled(100, 1000, 500, 20, .{ .lines = std.math.maxInt(i32) }));
}

test "what is dragged past the edge comes into view" {
    // in view already: nothing moves
    try testing.expectEqual(100, scroll.reveal(100, 1000, 500, 300, 10));
    // past the far edge: the view moves just enough, with room beside it
    try testing.expectEqual(161, scroll.reveal(100, 1000, 500, 650, 10));
    // past the near edge
    try testing.expectEqual(40, scroll.reveal(100, 1000, 500, 50, 10));
    // never past the content
    try testing.expectEqual(500, scroll.reveal(100, 1000, 500, 5000, 10));
    try testing.expectEqual(0, scroll.reveal(100, 1000, 500, -50, 10));
}

test "a view scrolled at one DPI shows the same at another" {
    try testing.expectEqual(150, scroll.rescaled(100, 96, 144));
    try testing.expectEqual(100, scroll.rescaled(150, 144, 96));
    try testing.expectEqual(0, scroll.rescaled(0, 96, 192));
    try testing.expectEqual(13, scroll.rescaled(10, 96, 120));
    try testing.expectEqual(10, scroll.rescaled(13, 120, 96));
}
