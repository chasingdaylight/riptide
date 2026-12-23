//! Tests: a terminal row's text in pieces, a wide character and one with
//! marks each drawn alone in its cells.

const std = @import("std");
const rstd = @import("rstd");
const RowDraw = @import("../RowDraw.zig");
const core = @import("../../../ui/core/__root__.zig");

const testing = std.testing;
const vt = rstd.vt;

fn rowOf(cells: []const vt.Cell) RowDraw {
    const white: core.RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };
    return .{
        .cells = cells,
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
    // a, a CJK ideograph, e and a combining acute, a variation selector after b
    screen.feed("a\xe4\xb8\x80e\xcc\x81b\xef\xb8\x8ecd");
    const row = rowOf(screen.row(0));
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
    const consolas = cache.tagFromPath(testing.io, "consola.ttf") catch return error.SkipZigTest;
    var screen = try vt.Screen.init(testing.allocator, 5, 1, 0);
    defer screen.deinit();
    // a check mark, which Consolas lacks, and a box drawing line, which it has
    screen.feed("a\u{2714}\u{2500}b");
    const row = rowOf(screen.row(0));
    const pieces = try row.pieces(a, &cache, .{ .font = consolas, .color = row.colors.fg, .size = 10 });
    try testing.expectEqual(@as(usize, 3), pieces.len);
    for ([_][]const u8{ "a", "\u{2714}", "\u{2500}b " }, [_]usize{ 1, 1, 3 }, pieces) |want, cells, p| {
        try testing.expectEqual(cells, p.cells);
        try testing.expectEqualStrings(want, text(p));
    }
}
