//! Rectangles, the parts of a selected control the mouse can take hold of,
//! and what dragging each does. Everything is in pixels at 96 DPI.

const std = @import("std");

/// The step that positions and sizes snap to
pub const grid = 4;
/// The smallest width and height of a control
pub const min_size = 8;
/// The size of a selected control's handles
pub const handle = 7;

pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
    }

    /// Whether the two share a pixel, or touch when one of them is empty
    pub fn touches(a: Rect, b: Rect) bool {
        return a.x <= b.x + b.width and b.x <= a.x + a.width and a.y <= b.y + b.height and b.y <= a.y + a.height;
    }
};

/// The rectangle with corners at the two points, in either order
pub fn span(x0: i32, y0: i32, x1: i32, y1: i32) Rect {
    return .{ .x = @min(x0, x1), .y = @min(y0, y1), .width = @max(x0, x1) - @min(x0, x1), .height = @max(y0, y1) - @min(y0, y1) };
}

/// What the mouse holds of a control: all of it, or a handle on an edge or corner
pub const Part = enum {
    body,
    n,
    ne,
    e,
    se,
    s,
    sw,
    w,
    nw,

    const Sides = struct { left: bool = false, top: bool = false, right: bool = false, bottom: bool = false };

    fn sides(part: Part) Sides {
        return switch (part) {
            .body => .{},
            .n => .{ .top = true },
            .ne => .{ .top = true, .right = true },
            .e => .{ .right = true },
            .se => .{ .right = true, .bottom = true },
            .s => .{ .bottom = true },
            .sw => .{ .bottom = true, .left = true },
            .w => .{ .left = true },
            .nw => .{ .left = true, .top = true },
        };
    }
};

pub const handles = [_]Part{ .n, .ne, .e, .se, .s, .sw, .w, .nw };

/// The rectangle of a handle of a control at `r`: centered on its edge or corner
pub fn handleRect(r: Rect, part: Part) Rect {
    const s = part.sides();
    const cx = if (s.left) r.x - 1 else if (s.right) r.x + r.width else r.x + @divTrunc(r.width, 2);
    const cy = if (s.top) r.y - 1 else if (s.bottom) r.y + r.height else r.y + @divTrunc(r.height, 2);
    return .{ .x = cx - handle / 2, .y = cy - handle / 2, .width = handle, .height = handle };
}

/// A length at 96 DPI in the pixels of a window at `dpi`, rounded half away from zero
pub fn scale(value: i32, dpi: u32) i32 {
    const product = @as(i64, value) * dpi;
    const magnitude = @divTrunc(@as(i64, @intCast(@abs(product))) + 48, 96);
    return @intCast(if (product < 0) -magnitude else magnitude);
}

/// `value` at the nearest step of the grid
pub fn snap(value: i32) i32 {
    return @divFloor(value + grid / 2, grid) * grid;
}

/// The rectangle of a control that was at `start` when the mouse took hold
/// of `part` and has moved by `dx` and `dy` since
pub fn drag(start: Rect, part: Part, dx: i32, dy: i32) Rect {
    if (part == .body) return .{ .x = snap(start.x + dx), .y = snap(start.y + dy), .width = start.width, .height = start.height };
    const s = part.sides();
    var left = start.x;
    var top = start.y;
    var right = start.x + start.width;
    var bottom = start.y + start.height;
    if (s.left) left = @min(snap(left + dx), right - min_size);
    if (s.right) right = @max(snap(right + dx), left + min_size);
    if (s.top) top = @min(snap(top + dy), bottom - min_size);
    if (s.bottom) bottom = @max(snap(bottom + dy), top + min_size);
    return .{ .x = left, .y = top, .width = right - left, .height = bottom - top };
}

test drag {
    const start: Rect = .{ .x = 8, .y = 8, .width = 40, .height = 20 };
    try std.testing.expectEqual(Rect{ .x = 20, .y = 4, .width = 40, .height = 20 }, drag(start, .body, 11, -3));
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 52, .height = 32 }, drag(start, .se, 13, 11));
    try std.testing.expectEqual(Rect{ .x = 4, .y = 8, .width = 44, .height = 20 }, drag(start, .w, -5, 99));
    // an edge never crosses the one opposite
    try std.testing.expectEqual(Rect{ .x = 40, .y = 20, .width = 8, .height = 8 }, drag(start, .nw, 500, 500));
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 8, .height = 8 }, drag(start, .se, -500, -500));
}

test span {
    const r = span(30, 5, 10, 25);
    try std.testing.expectEqual(Rect{ .x = 10, .y = 5, .width = 20, .height = 20 }, r);
    try std.testing.expect(r.touches(.{ .x = 29, .y = 24, .width = 10, .height = 10 }));
    try std.testing.expect(!r.touches(.{ .x = 31, .y = 0, .width = 10, .height = 10 }));
    // a band that is a mere point still touches what is under it
    try std.testing.expect(span(15, 15, 15, 15).touches(r));
}

test handleRect {
    const r: Rect = .{ .x = 10, .y = 10, .width = 20, .height = 10 };
    try std.testing.expect(handleRect(r, .se).contains(30, 20));
    try std.testing.expect(handleRect(r, .nw).contains(9, 9));
    try std.testing.expect(!handleRect(r, .n).contains(10, 10));
}
