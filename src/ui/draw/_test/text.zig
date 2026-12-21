//! Tests: text drawn into buckets and onto rgl's software surface, with
//! fonts from the Windows fonts folder; one test writes a sample to
//! `.zig-cache/tmp/riptide-ui-text.png` to look at.

const std = @import("std");
const rstd = @import("rstd");
const draw = @import("../__root__.zig");
const font = @import("../../font/__root__.zig");
const fonts = @import("../../font/_test/fonts.zig");

const testing = std.testing;
const rgl = rstd.rgl;
const Bucket = draw.Bucket;
const PointF32 = rgl.geometry.PointF32;
const RGBA = rgl.color.RGBA;
const RGBAf32 = rgl.color.RGBAf32;

const black: RGBA = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
const white: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };

/// The rectangles of the bucket's UI passes.
fn instances(arena: std.mem.Allocator, bucket: *const Bucket) ![]rgl.rect.Instance {
    var out: std.ArrayList(rgl.rect.Instance) = .empty;
    for (bucket.passes.items.items) |pass| switch (pass) {
        .ui => |ui| for (ui.rects.items) |group| {
            for (group.batches.batches.items) |b| try out.appendSlice(arena, b.items());
        },
        else => {},
    };
    return out.items;
}

test "draw: text is a rectangle per visible glyph, in one atlas's group" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);

    var b: Bucket = .empty;
    const p: PointF32 = .{ .x = 3, .y = 20 };
    try b.text(arena, &cache, tag, 11, 0, 0, .{}, p, white, "a b.c");
    const insts = try instances(arena, &b);
    try testing.expectEqual(@as(usize, 4), insts.len);
    try testing.expectEqual(@as(usize, 1), b.passes.items.items[0].ui.rects.items.len);
    const run = try cache.runFromString(tag, 11, 0, 0, .{}, "a b.c");
    try testing.expectEqual(run.pieces[0].subrect, insts[0].src);
    try testing.expectEqual(p.x + run.pieces[0].offset.x, insts[0].dst.min.x);
    try testing.expectEqual(p.y + run.pieces[0].offset.y, insts[0].dst.min.y);
    // "b" is two advances along
    try testing.expectEqual(p.x + 2 * run.pieces[0].advance + run.pieces[2].offset.x, insts[1].dst.min.x);
}

test "draw: text on a software surface lights pixels only within its run" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.segoe);

    for ([_]font.RasterFlags{ .{}, .{ .hinted = true } }) |flags| {
        var b: Bucket = .empty;
        const p: PointF32 = .{ .x = 10, .y = 30 };
        const string = "Hello, gl\u{e9}yph!";
        try b.text(arena, &cache, tag, 11, 0, 0, flags, p, white, string);
        var surface = try rgl.Surface.init(arena, 140, 48, .{ .sw = .{ .fill = black } });
        try draw.submit(&surface, &b);

        const run = try cache.runFromString(tag, 11, 0, 0, flags, string);
        const x0: u32 = @intFromFloat(p.x);
        const x1: u32 = @intFromFloat(p.x + run.dim.x + 1);
        const y0: u32 = @intFromFloat(@floor(p.y - run.ascent - 1));
        const y1: u32 = @intFromFloat(@ceil(p.y + run.descent + 1));
        const target = surface.impl.sw.target;
        var lit: usize = 0;
        for (0..target.height) |y| for (0..target.width) |x| {
            const on = !target.getPixel(@intCast(x), @intCast(y)).equals(black);
            const inside = x >= x0 and x < x1 and y >= y0 and y < y1;
            if (on) {
                try testing.expect(inside);
                lit += 1;
            }
        };
        try testing.expect(lit > 100);
    }
}

test "draw: a run list too wide is cut short before its trailer" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);
    const col = try cache.columnSize(tag, 11);

    var list: draw.FStrList = .empty;
    try list.pushNew(arena, .{ .font = tag, .color = white, .size = 11, .underline_thickness = 1 }, .{}, "abcdefghij");
    const runs = try draw.frunsFromFstrs(arena, &cache, null, 0, &list);
    const trailer = try cache.runFromString(tag, 11, 0, 0, .{}, "...");

    // fits: every glyph and the underline
    var whole: Bucket = .empty;
    try whole.truncatedFancyRunList(arena, .zero, &runs, 20 * col, trailer);
    try testing.expectEqual(@as(usize, 11), (try instances(arena, &whole)).len);

    // 6 columns: 3 glyphs, the underline, then the trailer's 3, fading
    var cut: Bucket = .empty;
    try cut.truncatedFancyRunList(arena, .zero, &runs, 6 * col, trailer);
    const insts = try instances(arena, &cut);
    try testing.expectEqual(@as(usize, 7), insts.len);
    try testing.expect(insts[3].omit_texture);
    try testing.expectEqual(@as(f32, 3 * col), insts[3].dst.max.x);
    try testing.expectEqual(@as(f32, 1), insts[4].colors[0].a);
    try testing.expectEqual(@as(f32, 0.25), insts[6].colors[0].a);
    for (insts) |inst| try testing.expect(inst.dst.max.x <= 6 * col + 1);
}

test "draw: a sample of text written to a PNG" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const mono = try fonts.open(&cache, fonts.consolas);
    const sans = try fonts.open(&cache, fonts.segoe);

    var b: Bucket = .empty;
    const lines = [_]struct { tag: font.Tag, size: f32, flags: font.RasterFlags, text: []const u8 }{
        .{ .tag = sans, .size = 11, .flags = .{}, .text = "Segoe UI 11: The quick brown fox jumps over the lazy dog." },
        .{ .tag = sans, .size = 11, .flags = .{ .hinted = true }, .text = "Hinted: The quick brown fox jumps over the lazy dog." },
        .{ .tag = mono, .size = 11, .flags = .{}, .text = "Consolas 11: fn main() !void { x[i] = 0x7f; } // caf\u{e9}" },
        .{ .tag = mono, .size = 11, .flags = .{ .hinted = true }, .text = "Hinted:\tfn main() !void { x[i] = 0x7f; }" },
        .{ .tag = sans, .size = 20, .flags = .{}, .text = "Segoe UI 20: Sphinx of black quartz" },
        .{ .tag = mono, .size = 20, .flags = .{ .hinted = true }, .text = "Consolas 20: {}[]()<>|@#$%&*" },
    };
    var y: f32 = 4;
    for (lines) |l| {
        const m = cache.metrics(l.tag, l.size);
        y += @ceil(m.ascent);
        try b.text(arena, &cache, l.tag, l.size, 0, 4 * try cache.columnSize(l.tag, l.size), l.flags, .{ .x = 6, .y = y }, white, l.text);
        y += @ceil(m.descent + m.line_gap);
    }
    var surface = try rgl.Surface.init(arena, 520, @intFromFloat(y + 4), .{ .sw = .{ .fill = .{ .r = 30, .g = 30, .b = 36, .a = 255 } } });
    try draw.submit(&surface, &b);

    const png = try rgl.codecs.png.encode(arena, &surface.impl.sw.target);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(testing.io, ".zig-cache/tmp");
    try dir.writeFile(testing.io, .{ .sub_path = ".zig-cache/tmp/riptide-ui-text.png", .data = png });
}
