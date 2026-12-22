//! Tests: Up and Down go by the rows lines wrap to, and an editor with
//! wrapping shows a long line as several rows and does not scroll across.

const std = @import("std");
const text = @import("rstd").text;
const core = @import("../../core/__root__.zig");
const editor = @import("../__root__.zig");
const view_test = @import("view.zig");

const testing = std.testing;
const Buffer = text.Buffer;
const Event = core.Event;

fn vertical(arena: std.mem.Allocator, buf: *Buffer, dy: i32, columns: u64) !void {
    const ev: Event = .{ .kind = .navigate, .delta_unit = .char, .delta_2s32 = .{ .x = 0, .y = dy } };
    _ = try editor.keys.apply(arena, buf, &ev, .{ .motion = .{ .wrap_columns = columns } });
}

test "editor: Up and Down go by the rows a line wraps to" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // rows "aaaa ", "bbbb ", "cccc", then "xy" and an empty line
    var buf: Buffer = try .initText(testing.allocator, "aaaa bbbb cccc\nxy\n");
    defer buf.deinit();
    try buf.setSelections(&.{.at(2)}, 0);
    const down = [_]u64{ 7, 12, 17, 18 };
    for (down) |want| {
        try vertical(arena, &buf, 1, 5);
        try testing.expectEqual(want, buf.primarySelection().cursor);
    }
    const up = [_]u64{ 17, 12, 7, 2, 2 };
    for (up) |want| {
        try vertical(arena, &buf, -1, 5);
        try testing.expectEqual(want, buf.primarySelection().cursor);
    }
    // where a row ends, the cursor is at the next row's start
    try buf.setSelections(&.{.at(5)}, 0);
    try vertical(arena, &buf, -1, 5);
    try testing.expectEqual(@as(u64, 0), buf.primarySelection().cursor);
    // a goal past a row that goes on stops before its last character
    try buf.setSelections(&.{.{ .cursor = 4, .mark = 4, .goal = 5 }}, 0);
    try vertical(arena, &buf, 1, 5);
    try testing.expectEqual(@as(u64, 9), buf.primarySelection().cursor);
    const rows = try editor.wrap.lineRows(arena, &buf, 0, 5, 4);
    try testing.expectEqual(@as(usize, 3), rows.len);
    try testing.expectEqual(@as(u64, 10), rows[2].min);
    // without wrapping, by lines
    try buf.setSelections(&.{.at(2)}, 0);
    try vertical(arena, &buf, 1, 0);
    try testing.expectEqual(@as(u64, 17), buf.primarySelection().cursor);
}

test "editor: a wrapped line shows as rows, the cursor moving down them" {
    var fx: view_test.Fixture = undefined;
    try fx.init(2);
    defer fx.deinit();
    var long: std.ArrayList(u8) = .empty;
    defer long.deinit(testing.allocator);
    for (0..80) |_| try long.appendSlice(testing.allocator, "word ");
    try long.append(testing.allocator, '\n');
    try fx.buf.replace(.{ .min = 0, .max = 0 }, long.items);
    try fx.buf.setSelections(&.{.at(0)}, 0);
    _ = try fx.frame(true);
    _ = try fx.frame(true);
    const plain = fx.lineBoxes();
    fx.wrap = true;
    _ = try fx.frame(true);
    const before = try fx.frame(true);
    try testing.expect(fx.lineBoxes() >= plain + 4);
    try testing.expectEqual(@as(i64, 0), fx.st.scroll.x.idx);
    try fx.h.push(.{ .kind = .navigate, .delta_unit = .char, .delta_2s32 = .{ .x = 0, .y = 1 } });
    _ = try fx.frame(true);
    const after = try fx.frame(true);
    const c = fx.buf.primarySelection().cursor;
    try testing.expectEqual(@as(u64, 0), fx.buf.lineOf(c));
    try testing.expect(c > 0);
    const a = before.cursor_anchor orelse return error.TestUnexpectedResult;
    const b = after.cursor_anchor orelse return error.TestUnexpectedResult;
    try testing.expect(b.y > a.y);
}
