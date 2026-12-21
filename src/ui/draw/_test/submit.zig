//! Tests: buckets submitted to rgl's software surface, checked by pixel.

const std = @import("std");
const rstd = @import("rstd");
const draw = @import("../__root__.zig");

const testing = std.testing;
const rgl = rstd.rgl;
const Bounds = rgl.rect.Bounds;
const Bucket = draw.Bucket;
const RGBA = rgl.color.RGBA;
const RGBAf32 = rgl.color.RGBAf32;

const size = 16;
const black: RGBA = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
const white: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };

fn box(x0: f32, y0: f32, x1: f32, y1: f32) Bounds {
    return .{ .min = .{ .x = x0, .y = y0 }, .max = .{ .x = x1, .y = y1 } };
}

fn surfaceOf(arena: std.mem.Allocator, bucket: *const Bucket) !rgl.Surface {
    var surface = try rgl.Surface.init(arena, size, size, .{ .sw = .{ .fill = black } });
    try draw.submit(&surface, bucket);
    return surface;
}

/// Checks that exactly the pixels from (x0, y0) to (x1, y1) are lit.
fn expectLit(surface: *const rgl.Surface, x0: u32, y0: u32, x1: u32, y1: u32) !void {
    const target = surface.impl.sw.target;
    for (0..size) |y| for (0..size) |x| {
        const inside = x >= x0 and x < x1 and y >= y0 and y < y1;
        try testing.expectEqual(inside, !target.getPixel(@intCast(x), @intCast(y)).equals(black));
    };
}

test "draw: a clipped rectangle fills only its clip" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var b: Bucket = .empty;
    _ = try b.pushClip(arena, box(4, 5, 9, 12));
    _ = try b.rect(arena, box(0, 0, 16, 16), white, 0, 0, 0);
    _ = b.popClip();
    const surface = try surfaceOf(arena, &b);
    try expectLit(&surface, 4, 5, 9, 12);
}

test "draw: a transformed rectangle is moved and scaled" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var b: Bucket = .empty;
    _ = try b.pushXform(arena, .{ .{ 2, 0, 5 }, .{ 0, 1, 3 }, .{ 0, 0, 1 } });
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    const surface = try surfaceOf(arena, &b);
    try expectLit(&surface, 5, 3, 13, 7);
}

test "draw: groups after a blur are still drawn, the blur skipped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var b: Bucket = .empty;
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    _ = try b.blur(arena, box(0, 0, 16, 16), 4, 0);
    _ = try b.rect(arena, box(4, 0, 8, 4), white, 0, 0, 0);
    const surface = try surfaceOf(arena, &b);
    try expectLit(&surface, 0, 0, 8, 4);
}

test "draw: a sub-bucket is drawn under the parent's transform and clip" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var child: Bucket = .empty;
    _ = try child.rect(arena, box(0, 0, 8, 8), white, 0, 0, 0);

    var parent: Bucket = .empty;
    _ = try parent.pushXform(arena, .{ .{ 1, 0, 4 }, .{ 0, 1, 4 }, .{ 0, 0, 1 } });
    _ = try parent.pushClip(arena, box(0, 0, 10, 10));
    try parent.subBucket(arena, &child);
    const surface = try surfaceOf(arena, &parent);
    try expectLit(&surface, 4, 4, 10, 10);
}
