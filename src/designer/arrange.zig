//! Aligning and spacing controls, done on their rectangles

const std = @import("std");

const geometry = @import("geometry.zig");

const Rect = geometry.Rect;

/// What lines up when controls are aligned
pub const Edge = enum { lefts, centers, rights, tops, middles, bottoms };

/// The direction in which controls are spaced
pub const Axis = enum { across, down };

/// How many controls must be selected for alignment, and for spacing
pub const align_needs = 2;
pub const space_needs = 3;

/// `r` moved so that its `edge` lines up with that of `to`; its size stays
pub fn aligned(r: Rect, to: Rect, edge: Edge) Rect {
    var moved = r;
    switch (edge) {
        .lefts => moved.x = to.x,
        .centers => moved.x = to.x + @divFloor(to.width - r.width, 2),
        .rights => moved.x = to.x + to.width - r.width,
        .tops => moved.y = to.y,
        .middles => moved.y = to.y + @divFloor(to.height - r.height, 2),
        .bottoms => moved.y = to.y + to.height - r.height,
    }
    return moved;
}

/// Spaces `rects` evenly along `axis`: taken in the order of their left
/// (or top) edges, the first and the last stay, and the gaps between
/// neighbors become equal. Fewer than three are left alone.
pub fn space(gpa: std.mem.Allocator, rects: []Rect, axis: Axis) error{OutOfMemory}!void {
    if (rects.len < space_needs) return;
    const order = try gpa.alloc(usize, rects.len);
    defer gpa.free(order);
    for (order, 0..) |*o, i| o.* = i;
    const by: By = .{ .rects = rects, .axis = axis };
    std.mem.sort(usize, order, by, By.lessThan);

    const first = rects[order[0]];
    const last = rects[order[order.len - 1]];
    var sizes: i32 = 0;
    for (order) |i| sizes += by.size(rects[i]);
    const gaps = by.start(last) + by.size(last) - by.start(first) - sizes;
    const n: i32 = @intCast(order.len - 1);
    var before: i32 = 0;
    for (order, 0..) |i, k| {
        const at = by.start(first) + before + @divFloor(gaps * @as(i32, @intCast(k)), n);
        before += by.size(rects[i]);
        switch (axis) {
            .across => rects[i].x = at,
            .down => rects[i].y = at,
        }
    }
}

const By = struct {
    rects: []const Rect,
    axis: Axis,

    fn start(by: By, r: Rect) i32 {
        return switch (by.axis) {
            .across => r.x,
            .down => r.y,
        };
    }

    fn size(by: By, r: Rect) i32 {
        return switch (by.axis) {
            .across => r.width,
            .down => r.height,
        };
    }

    // by position, then by index, so that the order is the same each time
    fn lessThan(by: By, a: usize, b: usize) bool {
        const sa = by.start(by.rects[a]);
        const sb = by.start(by.rects[b]);
        return sa < sb or (sa == sb and a < b);
    }
};
