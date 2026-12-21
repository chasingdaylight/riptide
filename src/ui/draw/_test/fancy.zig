//! Tests: fancy string lists and the runs they lay out as.

const std = @import("std");
const rstd = @import("rstd");
const draw = @import("../__root__.zig");
const font = @import("../../font/__root__.zig");
const fonts = @import("../../font/_test/fonts.zig");

const testing = std.testing;
const RGBAf32 = rstd.rgl.color.RGBAf32;

const white: RGBAf32 = .{ .r = 1, .g = 1, .b = 1, .a = 1 };
const red: RGBAf32 = .{ .r = 1, .g = 0, .b = 0, .a = 1 };

test "draw: fancy strings are pushed, overridden, joined and copied" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text_font: font.Tag = @fromBackingInt(0);
    const icon_font: font.Tag = @fromBackingInt(1);
    const params: draw.FStrParams = .{ .font = text_font, .color = white, .size = 11 };

    var list: draw.FStrList = .empty;
    try list.pushNew(arena, params, .{ .color = red, .underline_thickness = 1 }, "world ");
    try list.pushFront(arena, .{ .string = "  hello ", .params = params });
    var icons: draw.FStrList = .empty;
    try icons.pushNew(arena, params, .{ .font = icon_font }, "*");
    try list.concatInPlace(arena, &icons);

    try testing.expectEqual(@as(usize, 0), icons.items.items.len);
    try testing.expectEqual(@as(usize, 3), list.items.items.len);
    try testing.expectEqual(@as(usize, 15), list.total_size);
    const second = list.items.items[1].params;
    try testing.expectEqual(red, second.color);
    try testing.expectEqual(@as(f32, 1), second.underline_thickness);
    try testing.expectEqual(@as(f32, 11), second.size);
    try testing.expectEqual(icon_font, list.items.items[2].params.font);

    try testing.expectEqualStrings("hello world", try list.toString(arena, icon_font));
    try testing.expectEqualStrings("hello world *", try list.toString(arena, null));

    const copy = try list.copy(arena);
    try testing.expectEqual(list.total_size, copy.total_size);
    try testing.expectEqualStrings("world ", copy.items.items[1].string);
    try testing.expect(copy.items.items[1].string.ptr != list.items.items[1].string.ptr);
}

test "draw: fancy runs are laid out one after another" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);
    const col = try cache.columnSize(tag, 11);

    var list: draw.FStrList = .empty;
    try list.pushNew(arena, .{ .font = tag, .color = white, .size = 11 }, .{}, "abc");
    // the tab stop is counted from the line's start, not this string's
    try list.pushNew(arena, .{ .font = tag, .color = red, .size = 11, .strikethrough_thickness = 1 }, .{}, "\tx");
    const runs = try draw.frunsFromFstrs(arena, &cache, tag, 8 * col, &list);
    try testing.expectEqual(@as(usize, 2), runs.items.items.len);
    try testing.expectEqual(5 * col, runs.items.items[1].run.pieces[0].advance);
    try testing.expectEqual(9 * col, runs.dim.x);
    try testing.expectEqual(red, runs.items.items[1].color);
    try testing.expectEqual(@as(f32, 1), runs.items.items[1].strikethrough_thickness);
    try testing.expect(runs.items.items[0].icon);
    try testing.expectEqual(runs.dim, try draw.dimFromFstrs(arena, &cache, 8 * col, &list));
}
