//! Tests: sizes of strings, the byte nearest an offset, and wrapping, in a
//! monospace font from the Windows fonts folder.

const std = @import("std");
const font = @import("../__root__.zig");
const fonts = @import("fonts.zig");

const testing = std.testing;

test "font: the byte nearest an x offset" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);
    const col = try cache.columnSize(tag, 11);

    const cases = [_]struct { x: f32, pos: usize }{
        .{ .x = -5, .pos = 0 },
        .{ .x = 0, .pos = 0 },
        .{ .x = 1.4 * col, .pos = 1 },
        .{ .x = 1.6 * col, .pos = 2 },
        .{ .x = 100 * col, .pos = 4 },
    };
    for (cases) |c| try testing.expectEqual(c.pos, try cache.charPosFromX(tag, 11, 0, 0, "abcd", c.x));
    // offsets count bytes: "é" is two
    try testing.expectEqual(@as(usize, 3), try cache.charPosFromX(tag, 11, 0, 0, "\u{e9}bc", 2 * col));
}

test "font: the size of a list of strings" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    const tag = try fonts.open(&cache, fonts.consolas);
    const col = try cache.columnSize(tag, 11);
    const d = try cache.dimFromStrings(tag, 11, 0, 0, &.{ "ab", "", "cde" });
    try testing.expectEqual(5 * col, d.x);
    try testing.expectEqual((try cache.dimFromString(tag, 11, 0, 0, "ab")).y, d.y);
    try testing.expectEqual(@as(f32, 0), (try cache.dimFromString(tag, 11, 0, 0, "   ")).y);
}

fn expectLines(expected: []const []const u8, actual: []const []const u8) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| try testing.expectEqualStrings(e, a);
}

test "font: wrapping at spaces and inside words too long for a line" {
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const tag = try fonts.open(&cache, fonts.consolas);
    const col = try cache.columnSize(tag, 11);

    try expectLines(&.{ "the quick", "brown fox", "jumps" }, try cache.wrappedLines(arena, tag, 11, 0, 0, "the quick brown fox jumps", 10.5 * col));
    try expectLines(&.{"fits"}, try cache.wrappedLines(arena, tag, 11, 0, 0, "  fits  ", 20 * col));
    try expectLines(&.{ "abcd", "efgh", "ij" }, try cache.wrappedLines(arena, tag, 11, 0, 0, "abcdefghij", 4.5 * col));
    try expectLines(&.{ "hello", "world" }, try cache.wrappedLines(arena, tag, 11, 0, 0, "hello world   ", 7.5 * col));
    try expectLines(&.{}, try cache.wrappedLines(arena, tag, 11, 0, 0, "", 10 * col));
    // no room at all: one character a line, and no endless loop
    try expectLines(&.{ "a", "b", "c" }, try cache.wrappedLines(arena, tag, 11, 0, 0, "ab c", 0));
}
