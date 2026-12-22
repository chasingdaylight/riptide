//! Tests: the protocol's positions in a text buffer, both ways.

const std = @import("std");
const text = @import("rstd").text;
const positions = @import("../positions.zig");

const testing = std.testing;

test "lsp positions: offsets and positions in a buffer" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // the emoji is two UTF-16 units in four bytes; the line ends in CRLF
    var buf: text.Buffer = try .initText(testing.allocator, "ab\r\n\u{1F600}x\r\nend");
    defer buf.deinit();
    const x = 4 + 4;
    try testing.expectEqual(@as(u32, 1), (try positions.positionAt(a, &buf, x)).line);
    try testing.expectEqual(@as(u32, 2), (try positions.positionAt(a, &buf, x)).character);
    try testing.expectEqual(@as(u64, x), try positions.offsetAt(a, &buf, .{ .line = 1, .character = 2 }));
    // past a line's end, its end; past the last line, the text's
    try testing.expectEqual(@as(u64, 2), try positions.offsetAt(a, &buf, .{ .line = 0, .character = 9 }));
    try testing.expectEqual(buf.len(), try positions.offsetAt(a, &buf, .{ .line = 9, .character = 0 }));
}
