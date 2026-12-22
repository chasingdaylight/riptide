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
