//! Tests: fonts opened, metrics, runs and their caching, with fonts from the
//! Windows fonts folder.

const std = @import("std");
const font = @import("../__root__.zig");
const fonts = @import("fonts.zig");

const testing = std.testing;

test "font: metrics are sane and scale with the size" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);

    const small = cache.metrics(tag, 11);
    const big = cache.metrics(tag, 22);
    try testing.expect(small.ascent > 0 and small.descent > 0);
    try testing.expect(small.ascent > small.descent);
    try testing.expect(small.capital_height > 0 and small.capital_height < small.ascent);
    try testing.expect(small.lineHeight() >= small.ascent + small.descent);
    // 11 points are about 15 pixels at 96 DPI
    try testing.expect(small.lineHeight() > 12 and small.lineHeight() < 22);
    try testing.expectApproxEqAbs(2 * small.ascent, big.ascent, 0.01);
    try testing.expectApproxEqAbs(2 * small.lineHeight(), big.lineHeight(), 0.01);
}

test "font: a path or the same bytes give the same tag; bad fonts are errors" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);
    try testing.expectEqual(tag, try cache.tagFromPath(testing.io, fonts.consolas));
    try testing.expectEqualStrings(fonts.consolas, cache.pathFromTag(tag));

    const data = try std.Io.Dir.cwd().readFileAlloc(testing.io, fonts.consolas, testing.allocator, .limited(font.Cache.max_font_bytes));
    defer testing.allocator.free(data);
    const from_data = try cache.tagFromData(data);
    try testing.expect(from_data != tag);
    try testing.expectEqual(from_data, try cache.tagFromData(data));
    try testing.expectEqualStrings("", cache.pathFromTag(from_data));
    try testing.expectEqual(cache.metrics(tag, 12), cache.metrics(from_data, 12));

    try testing.expectError(error.FontInvalid, cache.tagFromData("not a font at all, only some words"));
    try testing.expectError(error.FontInvalid, cache.tagFromData(data[0..64]));
    try testing.expectError(error.FontNotFound, cache.tagFromPath(testing.io, "C:\\Windows\\Fonts\\no-such-font.ttf"));
}

test "font: an ASCII run has a piece per character whose advances add up" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.segoe);

    const text = "Hello, world";
    const run = try cache.runFromString(tag, 11, 0, 0, .{}, text);
    try testing.expectEqual(text.len, run.pieces.len);
    var sum: f32 = 0;
    for (run.pieces, text) |p, c| {
        sum += p.advance;
        try testing.expectEqual(@as(u16, 1), p.decode_size);
        try testing.expect(p.advance > 0);
        try testing.expectEqual(@floor(p.advance), p.advance);
        if (c == ' ') {
            try testing.expect(p.texture == null);
        } else {
            const texture = p.texture orelse return error.TestExpectedTexture;
            const s = p.subrect.size();
            try testing.expect(s.x > 0 and s.y > 0);
            try testing.expect(p.subrect.max.x <= @as(f32, @floatFromInt(texture.width)));
            // a glyph's top is above the baseline
            try testing.expect(p.offset.y < 0);
        }
    }
    try testing.expectEqual(sum, run.dim.x);
    try testing.expectEqual(@round(cache.metrics(tag, 11).lineHeight()) + 1, run.dim.y);
    try testing.expectEqual(cache.metrics(tag, 11).ascent, run.ascent);
    try testing.expectEqual(cache.metrics(tag, 11).descent, run.descent);
}

test "font: a monospace font's columns, and a hinted run" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);

    const col = try cache.columnSize(tag, 11);
    try testing.expect(col > 4 and col < 12);
    try testing.expectEqual(4 * col, (try cache.dimFromString(tag, 11, 0, 0, "iW.m")).x);
    for ([_]font.RasterFlags{ .{ .hinted = true }, .{ .hinted = true, .smooth = true } }) |flags| {
        const run = try cache.runFromString(tag, 11, 0, 0, flags, "iW.m");
        for (run.pieces) |p| {
            try testing.expectEqual(run.pieces[0].advance, p.advance);
            try testing.expect(p.texture != null);
        }
    }
}

test "font: a tab advances to the next tab stop and is not cached" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);
    const col = try cache.columnSize(tag, 11);

    const run = try cache.runFromString(tag, 11, 0, 40, .{}, "a\tb");
    try testing.expectEqual(@as(usize, 3), run.pieces.len);
    try testing.expectEqual(40 - col, run.pieces[1].advance);
    try testing.expect(run.pieces[1].texture == null);
    try testing.expectEqual(40 + col, run.dim.x);

    const shifted = try cache.runFromString(tag, 11, 13, 40, .{}, "a\tb");
    try testing.expectEqual(40 - @rem(13 + col, 40), shifted.pieces[1].advance);
    // a tab size of 0 draws a space
    const zero = try cache.runFromString(tag, 11, 0, 0, .{}, "a\tb");
    try testing.expectEqual(col, zero.pieces[1].advance);
}

test "font: non-ASCII text and bytes that are not UTF-8 do not fail" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);

    // Consolas has no CJK: its missing glyph is drawn
    const text = "caf\u{e9} \u{4e2d} \xff!";
    for ([_]font.RasterFlags{ .{}, .{ .hinted = true } }) |flags| {
        const run = try cache.runFromString(tag, 11, 0, 0, flags, text);
        try testing.expectEqual(@as(usize, 9), run.pieces.len);
        var bytes: usize = 0;
        for (run.pieces) |p| bytes += p.decode_size;
        try testing.expectEqual(text.len, bytes);
        try testing.expectEqual(@as(u16, 2), run.pieces[3].decode_size);
        try testing.expectEqual(@as(u16, 3), run.pieces[5].decode_size);
        try testing.expect(run.pieces[3].texture != null);
        try testing.expect(run.pieces[5].texture != null);
        try testing.expectEqual(@as(u16, 1), run.pieces[7].decode_size);
        try testing.expect(run.pieces[7].texture != null);
    }
}

test "font: the same string comes from the cache until the frame ends" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);

    const a = try cache.runFromString(tag, 11, 0, 0, .{}, "cached");
    const b = try cache.runFromString(tag, 11, 0, 0, .{}, "cached");
    try testing.expectEqual(a.pieces.ptr, b.pieces.ptr);
    // another size or flags is another style
    const c = try cache.runFromString(tag, 12, 0, 0, .{}, "cached");
    try testing.expect(c.pieces.ptr != a.pieces.ptr);
    const style = try cache.styleOf(tag, 11, .{});
    const glyphs = style.glyphs.count();
    try testing.expectEqual(@as(usize, 5), glyphs);

    cache.frame();
    const d = try cache.runFromString(tag, 11, 0, 0, .{}, "cached");
    try testing.expectEqual(b.dim, d.dim);
    try testing.expectEqual(glyphs, style.glyphs.count());
    try testing.expectEqual(d.pieces.ptr, (try cache.runFromString(tag, 11, 0, 0, .{}, "cached")).pieces.ptr);

    cache.reset();
    try testing.expectEqual(@as(usize, 0), cache.atlases.items.len);
    const e = try cache.runFromString(tag, 11, 0, 0, .{}, "cached");
    try testing.expectEqual(b.dim, e.dim);
    try testing.expectEqual(@as(usize, 1), cache.atlases.items.len);
}

test "font: a size of 0 lays out nothing" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);
    const run = try cache.runFromString(tag, 0, 0, 0, .{ .hinted = true }, "abc");
    try testing.expectEqual(@as(usize, 3), run.pieces.len);
    try testing.expectEqual(@as(f32, 0), run.dim.x);
    try testing.expect(run.pieces[0].texture == null);
}
