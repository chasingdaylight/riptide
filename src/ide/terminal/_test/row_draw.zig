//! Tests: a terminal row's text in pieces, a wide character and one with
//! marks each drawn alone in its cells.

const std = @import("std");
const rstd = @import("rstd");
const RowDraw = @import("../RowDraw.zig");
const core = @import("../../../ui/core/__root__.zig");
const fonts = @import("../../../ui/core/_test/fonts.zig");

const testing = std.testing;
const vt = rstd.vt;

/// A row that `cache` draws; only `draw` needs one.
fn rowOf(cells: []const vt.Cell, cache: *rstd.rgl.font.cache.Cache) RowDraw {
    const white: core.RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };
    return .{
        .cells = cells,
        .cache = cache,
        .char_w = 8,
        .pad = 0,
        .colors = .{ .fg = white, .bg = white, .cursor = white, .selection = white, .basic = @splat(white) },
        .cursor = null,
        .shape = .block,
        .focused = false,
        .selected = null,
    };
}

fn text(p: RowDraw.Piece) []const u8 {
    return p.fstrs.items.items[0].string;
}

test "ide terminal row: wide characters and marks are pieces of their own" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var screen = try vt.Screen.init(testing.allocator, 8, 1, 0);
    defer screen.deinit();
    var cache: rstd.rgl.font.cache.Cache = .init(testing.allocator);
    defer cache.deinit();
    // a, a CJK ideograph, e and a combining acute, a variation selector after b
    screen.feed("a\xe4\xb8\x80e\xcc\x81b\xef\xb8\x8ecd");
    const row = rowOf(screen.row(0), &cache);
    const params: rstd.rgl.drawlist.FStrParams = .{ .font = @fromBackingInt(0), .color = row.colors.fg, .size = 10 };
    const pieces = try row.pieces(a, null, params);
    try testing.expectEqual(@as(usize, 4), pieces.len);
    const want = [_]struct { usize, []const u8, []const u8 }{
        .{ 1, "a", "" },
        .{ 2, "\xe4\xb8\x80", "" },
        // the mark is drawn over its character (`RowDraw.Marks`)
        .{ 1, "e", "\xcc\x81" },
        // a selector after a character that has no variants is dropped
        .{ 4, "bcd ", "" },
    };
    for (want, pieces) |w, p| {
        try testing.expectEqual(w[0], p.cells);
        try testing.expectEqualStrings(w[1], text(p));
        try testing.expectEqualStrings(w[2], p.marks);
    }
}

test "ide terminal row: a character the code font lacks is a piece of its own" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var cache: rstd.rgl.font.cache.Cache = .init(testing.allocator);
    defer cache.deinit();
    const code = try fonts.open(&cache, fonts.code);
    var screen = try vt.Screen.init(testing.allocator, 5, 1, 0);
    defer screen.deinit();
    // a Georgian letter, which the code font lacks, and an arrow, which it has
    screen.feed("a\u{10D0}\u{2192}b");
    const row = rowOf(screen.row(0), &cache);
    const pieces = try row.pieces(a, &cache, .{ .font = code, .color = row.colors.fg, .size = 10 });
    try testing.expectEqual(@as(usize, 3), pieces.len);
    for ([_][]const u8{ "a", "\u{10D0}", "\u{2192}b " }, [_]usize{ 1, 1, 3 }, pieces) |want, cells, p| {
        try testing.expectEqual(cells, p.cells);
        try testing.expectEqualStrings(want, text(p));
    }
}

test "ide terminal row: an emoji of several characters is one piece, fitted to its cells" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var cache: rstd.rgl.font.cache.Cache = .init(testing.allocator);
    defer cache.deinit();
    const emoji = [_][]const u8{ "\u{1F600}", "\u{1F1EF}\u{1F1F5}", "\u{1F44D}\u{1F3FD}", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F466}", "1\u{FE0F}\u{20E3}" };
    for (emoji) |e| {
        var screen = try vt.Screen.init(testing.allocator, 6, 1, 0);
        defer screen.deinit();
        screen.feed(try std.mem.concat(a, u8, &.{ "a", e, "b" }));
        const row = rowOf(screen.row(0), &cache);
        const pieces = try row.pieces(a, null, .{ .font = @fromBackingInt(0), .color = row.colors.fg, .size = 10 });
        try testing.expectEqual(@as(usize, 3), pieces.len);
        try testing.expectEqualStrings(e, text(pieces[1]));
        try testing.expectEqualStrings("", pieces[1].marks);
        // libghostty-vt gives each two cells, of 8 pixels here
        try testing.expectEqual(@as(usize, 2), pieces[1].cells);
        try testing.expectEqual(@as(u16, 16), pieces[1].fstrs.items.items[0].params.raster_flags.max_advance);
        try testing.expectEqual(@as(u16, 0), pieces[0].fstrs.items.items[0].params.raster_flags.max_advance);
    }
}

test "ide terminal row: lines, blocks and separators are blanks in the text, drawn over their whole cells (#857)" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var cache: rstd.rgl.font.cache.Cache = .init(testing.allocator);
    defer cache.deinit();
    var screen = try vt.Screen.init(testing.allocator, 6, 1, 0);
    defer screen.deinit();
    screen.feed("a\u{2502}\u{2588}\u{E0B0}b");
    var row = rowOf(screen.row(0), &cache);
    const pieces = try row.pieces(a, &cache, .{ .font = try fonts.open(&cache, fonts.code), .color = row.colors.fg, .size = 10 });
    try testing.expectEqual(@as(usize, 1), pieces.len);
    try testing.expectEqualStrings("a   b ", text(pieces[0]));

    var box: core.Box = undefined;
    box.rect = .{ .min = .{ .x = 3, .y = 5 }, .max = .{ .x = 60, .y = 28 } };
    var bucket: rstd.rgl.drawlist.Bucket = .empty;
    try RowDraw.draw(&box, &bucket, a, &row);
    const drawn = bucket.passes.items.items[0].ui.rects.items[0].batches.batches.items[0].items();
    try testing.expectEqual(@as(usize, 3), drawn.len);
    for (drawn, 1..) |d, column| {
        const x = 3 + @as(f32, @floatFromInt(column)) * row.char_w;
        try testing.expectEqual(core.Bounds{ .min = .{ .x = x, .y = 5 }, .max = .{ .x = x + row.char_w, .y = 28 } }, d.dst);
    }
}
