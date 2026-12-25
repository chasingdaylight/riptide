//! Tests: the notes on an editor's lines: the most severe of a line's, and
//! their messages after its text, one line of each.

const std = @import("std");
const draw = @import("rstd").rgl.drawlist;
const notes = @import("../notes.zig");

const testing = std.testing;
const RGBAf32 = @import("rstd").rgl.color.RGBAf32;

test "editor notes: the most severe of a line's, and the messages after its text" {
    const list = [_]notes.Note{
        .{ .line = 2, .severity = .note, .message = "declared here" },
        .{ .line = 2, .severity = .@"error", .message = "bad\nsecond line" },
        .{ .line = 5, .severity = .warning, .message = "odd" },
    };
    try testing.expectEqual(@as(?notes.Severity, .@"error"), notes.worst(&list, 2));
    try testing.expectEqual(@as(?notes.Severity, .warning), notes.worst(&list, 5));
    try testing.expect(notes.worst(&list, 0) == null);

    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const palette: [3]RGBAf32 = .{ .{ .r = 1, .g = 0, .b = 0, .a = 1 }, .{ .r = 0, .g = 0, .b = 1, .a = 1 }, .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } };
    const params: draw.FStrParams = .{ .font = @fromBackingInt(0), .color = .{ .r = 1, .g = 1, .b = 1, .a = 1 }, .size = 10 };
    var fs: draw.FStrList = .empty;
    try fs.pushNew(a, params, .{}, "x = 1;");
    try notes.appendMessages(a, &fs, params, &palette, &list, 2);
    const items = fs.items.items;
    try testing.expectEqual(@as(usize, 5), items.len);
    try testing.expectEqualStrings("declared here", items[2].string);
    try testing.expectEqualStrings("bad", items[4].string);
    try testing.expectEqual(@as(f32, 1), items[4].params.color.r);
    try testing.expectEqual(@as(f32, 0.5), items[2].params.color.r);
}

test "editor notes: the bytes underlined, and the notes at a column" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = "const xyz = 1;";
    const list = [_]notes.Note{
        // a range, the word at a column, the end of the line, and none
        .{ .line = 0, .severity = .@"error", .message = "range", .start = 6, .end = 9 },
        .{ .line = 0, .severity = .warning, .message = "word", .start = 0 },
        .{ .line = 0, .severity = .note, .message = "end", .start = 99 },
        .{ .line = 0, .severity = .note, .message = "line" },
        .{ .line = 1, .severity = .note, .message = "other", .start = 0 },
    };
    const u = try notes.underlines(a, &list, 0, text);
    try testing.expectEqual(@as(usize, 3), u.len);
    try testing.expectEqual(@as(u64, 6), u[0].min);
    try testing.expectEqual(@as(u64, 9), u[0].max);
    try testing.expectEqual(@as(u64, 5), u[1].max);
    try testing.expectEqual(@as(u64, text.len - 1), u[2].min);
    try testing.expectEqual(notes.Severity.note, u[2].severity);
    const here = try notes.at(a, &list, 0, 7, text);
    try testing.expectEqual(@as(usize, 1), here.len);
    try testing.expectEqualStrings("range", here[0].message);
    try testing.expectEqual(@as(usize, 0), (try notes.at(a, &list, 0, 10, text)).len);
}
