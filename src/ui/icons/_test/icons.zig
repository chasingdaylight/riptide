//! Tests: one letter for each icon, the list names a glyph for each, the
//! icon font made from it draws them all inside the em box, and its
//! license list is the one in `licenses/`.

const std = @import("std");
const rstd = @import("rstd");
const icons = @import("../__root__.zig");
const made = @import("icon_font");
const list: rstd.rgl.font.iconfont.List = @import("../icons.zon");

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

test "icons: the list has each kind at its letter, and the font its glyph" {
    const sfnt = try Sfnt.init(testing.allocator, icons.font_data, .{});
    try testing.expectEqual(icons.icons.values.len, list.icons.len);
    for (std.enums.values(icons.Kind)) |kind| {
        const letter = icons.text(kind)[0];
        const entry = for (list.icons) |e| {
            if (std.mem.eql(u8, e.name, @tagName(kind))) break e;
        } else {
            std.debug.print("{t}: not in icons.zon\n", .{kind});
            return error.TestExpectedIcon;
        };
        try testing.expectEqual(@as(u21, letter), entry.code);
        if (sfnt.getGlyphIndex(letter) == null) return error.TestExpectedGlyph;
    }
}

test "icons: the license list in licenses/ is the one the build writes" {
    // line ends as LF, whatever the checkout made them
    var committed: std.ArrayList(u8) = .empty;
    defer committed.deinit(testing.allocator);
    for (made.committed_license) |c| if (c != '\r') try committed.append(testing.allocator, c);
    testing.expectEqualStrings(icons.license, committed.items) catch |err| {
        std.debug.print("licenses/icons.txt is not the generated one: run zig build icons-license\n", .{});
        return err;
    };
}

test "icons: the icon font draws every icon inside its em box" {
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
        const ink_end: f32 = @floatFromInt(bottom + 1);
        // the ink inside the em box, Fontello's: 0.85 em above the baseline to 0.15 below
        const high = -(p.offset.y + ink_top);
        const low = -(p.offset.y + ink_end);
        if (high > 0.85 * em + 2 or low < -0.15 * em - 2) {
            std.debug.print("{t}: ink from {d} to {d} of {d}\n", .{ kind, low, high, em });
            return error.TestExpectedInEm;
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
