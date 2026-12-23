//! Tests: the icon table names glyphs its fonts have, one letter each, and
//! the icon font draws them all at one size, centered on one line.

const std = @import("std");
const rstd = @import("rstd");
const icons = @import("../__root__.zig");

const fnt = rstd.rgl.font.cache;
const Sfnt = rstd.rgl.font.sfnt.Sfnt;
const testing = std.testing;

test "icons: each letter is one ASCII character, used once" {
    var seen: [128]bool = @splat(false);
    for (icons.icons.values) |icon| {
        try testing.expectEqual(@as(usize, 1), icon.letter.len);
        const c = icon.letter[0];
        try testing.expect(c > ' ' and c < 0x7f);
        try testing.expect(!seen[c]);
        seen[c] = true;
    }
}

test "icons: each glyph is in its set's font" {
    for (std.enums.values(icons.Set)) |set| {
        const sfnt = try Sfnt.init(testing.allocator, icons.fontData(set), .{});
        for (icons.icons.values) |icon| {
            if (icon.set != set) continue;
            if (sfnt.getGlyphIndex(icon.codepoint) == null) {
                std.debug.print("{t} {s}: no glyph U+{X}\n", .{ set, icon.name, icon.codepoint });
                return error.TestExpectedGlyph;
            }
        }
    }
}

test "icons: the icon font draws every icon, centered on the em box" {
    var cache: fnt.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try icons.open(&cache);
    const size = 24;
    const em = fnt.emPixels(size);
    for (std.enums.values(icons.Kind)) |kind| {
        const run = try cache.runFromString(tag, size, 0, 0, .{ .smooth = true }, icons.text(kind));
        try testing.expectEqual(@as(usize, 1), run.pieces.len);
        const p = run.pieces[0];
        const texture = p.texture orelse return error.TestExpectedTexture;
        try testing.expect(p.subrect.size().y <= em + 2);
        // the rows the glyph's ink covers, as some boxes reach the baseline
        const x0: u32 = @intFromFloat(p.subrect.min.x);
        const y0: u32 = @intFromFloat(p.subrect.min.y);
        var top: ?u32 = null;
        var bottom: u32 = 0;
        for (y0..@intFromFloat(p.subrect.max.y)) |y| for (x0..@intFromFloat(p.subrect.max.x)) |x| {
            if (texture.getPixel(@intCast(x), @intCast(y)).a > 64) {
                if (top == null) top = @intCast(y - y0);
                bottom = @intCast(y - y0);
            }
        };
        const ink_top: f32 = @floatFromInt(top orelse return error.TestExpectedInk);
        const ink_h: f32 = @floatFromInt(bottom + 1);
        // the middle of the ink, above the baseline, near the em box's
        const middle = -(p.offset.y + (ink_top + ink_h) / 2);
        if (@abs(middle - em / 2) > 0.15 * em) {
            std.debug.print("{t}: middle {d} of {d}\n", .{ kind, middle, em });
            return error.TestExpectedCentered;
        }
    }
}

test "icons: the core's icons are the reference's letters" {
    const info = icons.info(@fromBackingInt(@intCast(3)));
    try testing.expectEqual(@as(?fnt.Tag, @fromBackingInt(@intCast(3))), info.icon_font);
    try testing.expectEqualStrings("8", info.icon_kind_text_map.get(.right_arrow));
    try testing.expectEqualStrings("v", info.icon_kind_text_map.get(.down_caret));
    try testing.expectEqualStrings("1", info.icon_kind_text_map.get(.check_filled));
}
