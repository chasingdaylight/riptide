//! Tests: buckets built and checked as data: batch groups, stacks, passes,
//! sub-buckets, meshes and the bucket selection.

const std = @import("std");
const rstd = @import("rstd");
const draw = @import("../__root__.zig");

const testing = std.testing;
const rgl = rstd.rgl;
const Bounds = rgl.rect.Bounds;
const Bucket = draw.Bucket;
const RGBAf32 = rgl.color.RGBAf32;

const white: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };

fn box(x0: f32, y0: f32, x1: f32, y1: f32) Bounds {
    return .{ .min = .{ .x = x0, .y = y0 }, .max = .{ .x = x1, .y = y1 } };
}

fn translate(x: f32, y: f32) rgl.rect.Transform {
    return .{ .{ 1, 0, x }, .{ 0, 1, y }, .{ 0, 0, 1 } };
}

fn uiGroups(bucket: *const Bucket, pass_index: usize) []draw.Group2D {
    return bucket.passes.items.items[pass_index].ui.rects.items;
}

test "draw: rectangles share a group until a stack changes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var b: Bucket = .empty;
    const first = try b.rect(arena, box(0, 0, 4, 4), white, 2, 1, 0.5);
    try testing.expectEqual(@as(f32, 2), first.corner_radii[3]);
    try testing.expect(first.omit_texture);
    _ = try b.rect(arena, box(4, 0, 8, 4), white, 0, 0, 0);
    try testing.expectEqual(@as(usize, 1), b.passes.items.items.len);
    try testing.expectEqual(@as(usize, 1), uiGroups(&b, 0).len);
    try testing.expectEqual(@as(usize, 2), uiGroups(&b, 0)[0].batches.count);

    _ = try b.pushClip(arena, box(1, 1, 3, 3));
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    _ = b.popClip();
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    // pushing and popping the same value still starts a group
    _ = try b.pushTransparency(arena, 0);
    _ = b.popTransparency();
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);

    const groups = uiGroups(&b, 0);
    try testing.expectEqual(@as(usize, 4), groups.len);
    try testing.expectEqual(@as(?Bounds, null), groups[0].params.clip);
    try testing.expectEqual(@as(?Bounds, box(1, 1, 3, 3)), groups[1].params.clip);
    try testing.expectEqual(@as(?Bounds, null), groups[2].params.clip);
    try testing.expectEqual(@as(usize, 1), groups[3].batches.count);
}

test "draw: group parameters come from the stacks' tops" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var b: Bucket = .empty;
    _ = try b.pushFilter(arena, .bilinear);
    _ = try b.pushXform(arena, translate(3, 4));
    _ = try b.pushTransparency(arena, 0.25);
    _ = try b.rect(arena, box(0, 0, 1, 1), white, 0, 0, 0);
    const params = uiGroups(&b, 0)[0].params;
    try testing.expectEqual(rgl.three.Filter.bilinear, params.filter);
    try testing.expectEqual(translate(3, 4), params.xform);
    try testing.expectEqual(@as(f32, 0.25), params.transparency);
    try testing.expectEqual(@as(?*const rgl.RgbaImage, null), params.texture);
}

test "draw: stacks return what they hide and what they pop" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var b: Bucket = .empty;
    try testing.expectEqual(@as(f32, 0), b.topTransparency());
    try testing.expectEqual(@as(f32, 0), try b.pushTransparency(arena, 0.5));
    try testing.expectEqual(@as(f32, 0.5), try b.pushTransparency(arena, 0.75));
    try testing.expectEqual(@as(f32, 0.75), b.topTransparency());
    try testing.expectEqual(@as(f32, 0.75), b.popTransparency());
    try testing.expectEqual(@as(f32, 0.5), b.popTransparency());
    try testing.expectEqual(@as(f32, 0), b.topTransparency());
    try testing.expectEqual(@as(u64, 4), b.stack_gen);

    try testing.expectEqual(rgl.rect.identity, b.topXform());
    try testing.expectEqual(rgl.three.Filter.nearest, b.topFilter());
    try testing.expectEqual(@as(?Bounds, null), b.topClip());
}

test "draw: images take an untextured group and split on a new texture" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var tex_a = try rgl.RgbaImage.init(testing.allocator, 2, 2, rgl.color.RGBA.blank);
    defer tex_a.deinit(testing.allocator);
    var tex_b = try rgl.RgbaImage.init(testing.allocator, 2, 2, rgl.color.RGBA.blank);
    defer tex_b.deinit(testing.allocator);

    var b: Bucket = .empty;
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    const inst = try b.img(arena, box(0, 0, 2, 2), box(0, 0, 2, 2), &tex_a, white, 0, 0, 0);
    try testing.expect(!inst.omit_texture);
    try testing.expectEqual(box(0, 0, 2, 2), inst.src);
    _ = try b.img(arena, box(2, 0, 4, 2), box(0, 0, 2, 2), &tex_a, white, 0, 0, 0);
    _ = try b.img(arena, box(4, 0, 6, 2), box(0, 0, 2, 2), &tex_b, white, 0, 0, 0);
    // a rectangle joins whatever group is last
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);

    const groups = uiGroups(&b, 0);
    try testing.expectEqual(@as(usize, 2), groups.len);
    try testing.expectEqual(@as(?*const rgl.RgbaImage, &tex_a), groups[0].params.texture);
    try testing.expectEqual(@as(usize, 3), groups[0].batches.count);
    try testing.expectEqual(@as(?*const rgl.RgbaImage, &tex_b), groups[1].params.texture);
    try testing.expectEqual(@as(usize, 2), groups[1].batches.count);
}

test "draw: a blur is a pass of its own and ends the UI pass" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var b: Bucket = .empty;
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    _ = try b.pushClip(arena, box(0, 0, 8, 8));
    const blur = try b.blur(arena, box(1, 1, 3, 3), 6, 2);
    try testing.expectEqual(@as(?Bounds, box(0, 0, 8, 8)), blur.clip);
    try testing.expectEqual(@as(f32, 2), blur.corner_radii[0]);
    _ = try b.blur(arena, box(1, 1, 3, 3), 6, 2);
    _ = try b.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);

    const passes = b.passes.items.items;
    try testing.expectEqual(@as(usize, 4), passes.len);
    try testing.expectEqual(draw.PassKind.ui, std.meta.activeTag(passes[0]));
    try testing.expectEqual(draw.PassKind.blur, std.meta.activeTag(passes[1]));
    try testing.expectEqual(draw.PassKind.blur, std.meta.activeTag(passes[2]));
    try testing.expectEqual(draw.PassKind.ui, std.meta.activeTag(passes[3]));
    try testing.expect(passes[1].blur != passes[2].blur);
}

test "draw: a sub-bucket takes the parent's transform and clip" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var src: Bucket = .empty;
    _ = try src.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    _ = try src.pushClip(arena, box(0, 0, 10, 10));
    _ = try src.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    _ = try src.blur(arena, box(0, 0, 2, 2), 4, 0);

    var dst: Bucket = .empty;
    _ = try dst.rect(arena, box(0, 0, 1, 1), white, 0, 0, 0);
    _ = try dst.pushXform(arena, translate(5, 5));
    _ = try dst.pushClip(arena, box(0, 0, 12, 12));
    try dst.subBucket(arena, &src);

    const passes = dst.passes.items.items;
    try testing.expectEqual(@as(usize, 2), passes.len);
    const groups = uiGroups(&dst, 0);
    try testing.expectEqual(@as(usize, 3), groups.len);
    // an unclipped group takes the parent's clip
    try testing.expectEqual(translate(5, 5), groups[1].params.xform);
    try testing.expectEqual(@as(?Bounds, box(0, 0, 12, 12)), groups[1].params.clip);
    // a clipped one is moved by the transform, then cut to the parent's clip
    try testing.expectEqual(@as(?Bounds, box(5, 5, 12, 12)), groups[2].params.clip);
    try testing.expectEqual(src.passes.items.items[1].blur, passes[1].blur);

    // the instances are shared
    const shared = groups[2].batches.batches.items[0].items();
    try testing.expectEqual(uiGroups(&src, 0)[1].batches.batches.items[0].items().ptr, shared.ptr);
}

test "draw: a sub-bucket's next rectangle joins its last group" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var src: Bucket = .empty;
    _ = try src.rect(arena, box(0, 0, 4, 4), white, 0, 0, 0);
    var dst: Bucket = .empty;
    _ = try dst.rect(arena, box(0, 0, 1, 1), white, 0, 0, 0);
    try dst.subBucket(arena, &src);
    // as in the reference: no stack changed, so the copied group takes it
    _ = try dst.rect(arena, box(0, 0, 2, 2), white, 0, 0, 0);
    _ = try src.rect(arena, box(0, 0, 3, 3), white, 0, 0, 0);

    const dst_groups = uiGroups(&dst, 0);
    try testing.expectEqual(@as(usize, 2), dst_groups.len);
    try testing.expectEqual(@as(usize, 2), dst_groups[1].batches.count);
    try testing.expectEqual(box(0, 0, 2, 2), dst_groups[1].batches.batches.items[1].items()[0].dst);
    const src_items = uiGroups(&src, 0)[0].batches.batches.items[0].items();
    try testing.expectEqual(@as(usize, 2), src_items.len);
    try testing.expectEqual(box(0, 0, 3, 3), src_items[1].dst);
    try testing.expectEqual(box(0, 0, 4, 4), dst_groups[1].batches.batches.items[0].items()[0].dst);
}

test "draw: batches keep their instances in place" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: draw.BatchList(u32) = .empty;
    const first = try list.push(arena, 2);
    first.* = 7;
    for (0..5) |i| (try list.push(arena, 2)).* = @intCast(i);
    try testing.expectEqual(@as(u32, 7), first.*);
    try testing.expectEqual(@as(usize, 6), list.count);
    try testing.expectEqual(@as(usize, 3), list.batches.items.len);
    try testing.expectEqualSlices(u32, &.{ 3, 4 }, list.batches.items[2].items());
}

test "draw: meshes group by mesh, texture and filter" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const vertices = [_]rgl.three.Vertex{ .{ .pos = .{ 0, 0, 0, 1 } }, .{ .pos = .{ 1, 0, 0, 1 } }, .{ .pos = .{ 0, 1, 0, 1 } } };
    const indices = [_]u32{ 0, 1, 2 };
    var b: Bucket = .empty;
    const params = try b.geo3dBegin(arena, box(0, 0, 8, 8), rgl.three.identity, rgl.three.identity);
    _ = try b.mesh(arena, &vertices, &indices, .triangles, .{}, null, rgl.three.identity);
    _ = try b.mesh(arena, &vertices, &indices, .triangles, .{}, null, rgl.three.identity);
    _ = try b.pushFilter(arena, .bilinear);
    _ = try b.mesh(arena, &vertices, &indices, .triangles, .{}, null, rgl.three.identity);

    try testing.expectEqual(@as(usize, 1), b.passes.items.items.len);
    try testing.expectEqual(params, b.passes.items.items[0].geo3d);
    try testing.expectEqual(@as(usize, 64), params.mesh_slots.len);
    var groups: usize = 0;
    var instances: usize = 0;
    for (params.mesh_slots) |slot| {
        var node = slot;
        while (node) |n| : (node = n.next) {
            groups += 1;
            instances += n.batches.count;
        }
    }
    try testing.expectEqual(@as(usize, 2), groups);
    try testing.expectEqual(@as(usize, 3), instances);
}

test "draw: the djb2 hash" {
    try testing.expectEqual(@as(u64, 5381), draw.hashFromBytes(""));
    try testing.expectEqual(@as(u64, 5381 * 33 + 'a'), draw.hashFromBytes("a"));
}

test "draw: the selected bucket is the last pushed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var ctx: draw.Context = .empty;
    try testing.expectEqual(@as(?*Bucket, null), ctx.topBucket());
    const a = try Bucket.create(arena);
    const b = try Bucket.create(arena);
    try ctx.pushBucket(arena, a);
    try ctx.pushBucket(arena, b);
    try testing.expectEqual(@as(?*Bucket, b), ctx.topBucket());
    ctx.popBucket();
    try testing.expectEqual(@as(?*Bucket, a), ctx.topBucket());
    ctx.beginFrame();
    try testing.expectEqual(@as(?*Bucket, null), ctx.topBucket());
}
