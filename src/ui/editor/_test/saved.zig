//! Tests: what an editor keeps is the same made from its data.

const std = @import("std");
const Saved = @import("../Saved.zig");
const folds = @import("../folds.zig");
const State = @import("../view.zig").State;

const testing = std.testing;

test "editor saved: the scroll position, a line to go to and the folds closed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var a: State = .{ .scroll = .{ .y = .{ .idx = 40, .off = 0.5 } }, .contain_cursor = true, .goto_line = 9, .goto_column = 3 };
    for ([_]u64{ 7, 2 }) |row| a.closed.toggle(row);
    a.closed.version = 5;
    a.closed.lines = 60;
    const b = (try Saved.take(arena.allocator(), &a)).make();
    try testing.expectEqual(a.scroll, b.scroll);
    try testing.expect(b.contain_cursor and !b.center_cursor);
    try testing.expectEqual(@as(u64, 9), b.goto_line);
    try testing.expectEqual(@as(u64, 3), b.goto_column);
    try testing.expectEqualSlices(u64, a.closed.items(), b.closed.items());
    try testing.expectEqual(a.closed.version, b.closed.version);
    try testing.expectEqual(a.closed.lines, b.closed.lines);

    // more than there is place for, or one twice
    var rows: [folds.max_closed + 9]u64 = undefined;
    for (&rows, 0..) |*r, i| r.* = i / 2;
    const c = (Saved{ .closed = &rows }).make();
    try testing.expectEqual(@as(usize, folds.max_closed / 2), c.closed.len);
}
