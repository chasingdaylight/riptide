//! Tests: the bitmap and color views (#257) over a made-up process's
//! memory: their arguments, pixels and colors, their rows in a watch
//! tree, and a bitmap drawn without a window; writes
//! `.zig-cache/tmp/riptide-bitmap-view.png` to look at.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const fonts = @import("../../../ui/core/_test/fonts.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const png = @import("../../../ui/paint/_test/png.zig");
const made_up = @import("made_up_memory.zig");
const table = @import("../watch/table.zig");
const viz_views = @import("../viz_views/__root__.zig");

const testing = std.testing;
const rgl = rstd.rgl;
const draw = rgl.drawlist;
const font = rgl.font.cache;
const pixels = viz_views.pixels;
const RGBA = rgl.color.RGBA;
const base = made_up.base;

test "ide debugger viz views: pixels of each format, and short data" {
    const a = testing.allocator;
    try testing.expectEqual(pixels.Format.bgra8, pixels.Format.fromName("BGRA8"));
    try testing.expectEqual(pixels.Format.rgba8, pixels.Format.fromName("nothing"));
    try testing.expectEqual(@as(u64, 16), pixels.Format.rgba32.bytesPerPixel());
    const bgra = [_]u8{ 0, 0, 255, 255, 255, 0, 0, 128 };
    var img = (try pixels.imageOf(a, .bgra8, 2, 1, &bgra)) orelse return error.TestUnexpectedResult;
    defer img.deinit(a);
    try testing.expect(img.getPixel(0, 0).equals(.{ .r = 255, .g = 0, .b = 0, .a = 255 }));
    try testing.expect(img.getPixel(1, 0).equals(.{ .r = 0, .g = 0, .b = 255, .a = 128 }));
    const r32 = std.mem.toBytes([_]f32{0.5});
    var one = (try pixels.imageOf(a, .r32, 1, 1, &r32)) orelse return error.TestUnexpectedResult;
    defer one.deinit(a);
    try testing.expect(one.getPixel(0, 0).equals(.{ .r = 128, .g = 0, .b = 0, .a = 255 }));
    try testing.expectEqual(null, try pixels.imageOf(a, .rgba8, 2, 2, &bgra));
}

/// Two by two pixels at `base + 0x10`, red, green, blue and white, and a
/// pointer to them at `base`; a color at `base + 0x20`.
fn fill(mem: *made_up.Memory) void {
    std.mem.writeInt(u64, mem.bytes[0..8], base + 0x10, .little);
    @memcpy(mem.bytes[0x10..0x20], &[_]u8{ 255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255 });
    std.mem.writeInt(u32, mem.bytes[0x20..0x24], 0xff8000ff, .little);
}

test "ide debugger viz views: a bitmap's arguments by order and name, a color by its format" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    fill(&mem);
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);

    const e = try eval.bundles.evalFromString(&c, "bitmap((uint8 *)(*(uint64 *)0x1000), 2, 2)");
    const p = try viz_views.bitmap.paramsOf(&c, e);
    try testing.expectEqual(base + 0x10, p.base);
    try testing.expectEqual(@as(u32, 2), p.w);
    try testing.expectEqual(@as(u32, 2), p.h);
    try testing.expectEqual(pixels.Format.rgba8, p.format);
    const bytes = (try viz_views.bitmap.bytesOf(&c, a, e.space, p)) orelse return error.TestUnexpectedResult;
    try testing.expectEqualSlices(u8, mem.bytes[0x10..0x20], bytes);
    const named = try viz_views.bitmap.paramsOf(&c, try eval.bundles.evalFromString(&c, "bitmap((uint8 *)(*(uint64 *)0x1000), h=1, w=4, fmt=bgra8)"));
    try testing.expectEqual(@as(u32, 4), named.w);
    try testing.expectEqual(@as(u32, 1), named.h);
    try testing.expectEqual(pixels.Format.bgra8, named.format);

    // red in the high byte, unless the lens says otherwise
    const rgba = try viz_views.color.colorOf(&c, try eval.bundles.evalFromString(&c, "color(*(uint32 *)0x1020)"));
    try testing.expectEqual(@as(f32, 1), rgba.r);
    try testing.expectApproxEqAbs(@as(f32, 0.5), rgba.g, 0.01);
    try testing.expectEqual(@as(f32, 0), rgba.b);
    try testing.expectEqual(@as(f32, 1), rgba.a);
    const bgra = try viz_views.color.colorOf(&c, try eval.bundles.evalFromString(&c, "color(*(uint32 *)0x1020, bgra)"));
    try testing.expectEqual(@as(f32, 0), bgra.r);
    try testing.expectEqual(@as(f32, 1), bgra.b);
    try testing.expectEqual(@as(u32, 0xff8000ff), viz_views.color.u32Of(rgba));
}

test "ide debugger viz views: a view's rows are one item in the tree" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    fill(&mem);
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);
    var rules: eval.viz.core.ExpandRuleTable = .empty;
    try viz_views.pushRules(a, &rules);
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();

    const bmp = try table.treeOf(&c, a, &view, .{ .query = "bitmap((uint8 *)(*(uint64 *)0x1000), 2, 2)", .rules = &rules, .explicit_root = true });
    try testing.expectEqual(@as(u64, 1 + 8), bmp.count);
    try testing.expectEqual(@as(u64, 2), bmp.items);
    const rows = try eval.viz.rows.windowedFromBlockRanges(&c, a, &view, &bmp.ranges, .{ .min = 3, .max = 6 });
    try testing.expectEqual(1, rows.rows.len);
    try testing.expectEqual(@as(u64, 3), rows.rows[0].row.visual_size);
    try testing.expectEqual(@as(u64, 1), rows.rows[0].visual_size_skipped);
    try testing.expectEqual(@as(u64, 4), rows.rows[0].visual_size_chopped);
    const clr = try table.treeOf(&c, a, &view, .{ .query = "color(*(uint32 *)0x1020)", .rules = &rules, .explicit_root = true });
    try testing.expectEqual(@as(u64, 1 + 12), clr.count);
}

fn pixel(surface: *const rgl.Surface, x: f32, y: f32) RGBA {
    return surface.impl.sw.target.getPixel(@intFromFloat(x), @intFromFloat(y));
}

test "ide debugger viz views: a bitmap from made-up pixels drawn without a window" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    fill(&mem);
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const sans = try fonts.open(&cache, fonts.segoe);

    var h: harness.Harness = .init(&cache);
    defer h.deinit();
    h.theme = .{ .patterns = &.{.{ .tags = &.{"text"}, .linear = .{ .r = 0.2, .g = 0.2, .b = 0.2, .a = 1 } }} };
    var slot: viz_views.Slot = .{};
    const e = try eval.bundles.evalFromString(&c, "bitmap((uint8 *)(*(uint64 *)0x1000), 2, 2)");
    var image_box: ?*ui.core.Box = null;
    for (0..3) |_| {
        const s = try h.begin();
        _ = try s.push(.font, sans);
        _ = try s.push(.font_size, 10);
        try s.setNextRect(.{ .max = .{ .x = 200, .y = 100 } });
        const host = try s.buildBoxFromString(0, "host");
        _ = try s.push(.parent, host);
        _ = try viz_views.build(s, &c, .bitmap, e, .{ .x = 200, .y = 100 }, &slot);
        _ = s.pop(.parent);
        image_box = harness.findKey(host, "bmp_image");
        try h.end();
    }
    var bucket: draw.Bucket = .empty;
    try ui.paint.drawUi(&h.state, a, &bucket, .{});
    var surface = try rgl.Surface.init(a, 200, 100, .{ .sw = .{ .fill = .{ .r = 0, .g = 0, .b = 0, .a = 255 } } });
    try draw.submit(testing.allocator, &surface, &bucket);
    try png.write(a, &surface, ".zig-cache/tmp/riptide-bitmap-view.png");

    // fit to 0.8 of the height: 40 pixels a pixel, centered
    try testing.expectEqual(@as(f32, 40), slot.bitmap.zoom);
    const box = image_box orelse return error.TestUnexpectedResult;
    try harness.expectRect(.{ 60, 10, 140, 90 }, box);
    const red = pixel(&surface, 80, 30);
    const green = pixel(&surface, 120, 30);
    const blue = pixel(&surface, 80, 70);
    const white = pixel(&surface, 120, 70);
    try testing.expect(red.r > 200 and red.g < 50 and red.b < 50);
    try testing.expect(green.g > 200 and green.r < 50 and green.b < 50);
    try testing.expect(blue.b > 200 and blue.r < 50 and blue.g < 50);
    try testing.expect(white.r > 200 and white.g > 200 and white.b > 200);
}
