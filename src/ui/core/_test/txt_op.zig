//! Tests: text operations from events on a single line.

const std = @import("std");
const core = @import("../__root__.zig");

const testing = std.testing;
const flag = core.event_flag;
const Event = core.Event;

/// The line edit's loop body (`ui_line_edit`): the op applied to `text`.
const Line = struct {
    buf: [64]u8 = undefined,
    len: usize = 0,
    cursor: u64 = 0,
    mark: u64 = 0,
    copied: []const u8 = "",

    fn init(s: []const u8, cursor: u64, mark: u64) Line {
        var l: Line = .{ .cursor = cursor, .mark = mark, .len = s.len };
        @memcpy(l.buf[0..s.len], s);
        return l;
    }

    fn text(self: *const Line) []const u8 {
        return self.buf[0..self.len];
    }

    fn apply(self: *Line, arena: std.mem.Allocator, ev: Event) !void {
        const s = self.text();
        const op = try core.singleLineTxtOpFromEvent(arena, &ev, s, .{ .min = 0, .max = s.len }, self.cursor, self.mark);
        // the copy is a slice of the buffer the replace overwrites
        if (ev.flags & flag.copy != 0) self.copied = try arena.dupe(u8, op.copy);
        if (op.range.min != op.range.max or op.replace.len != 0) {
            const new = try core.pushStringReplaceRange(arena, s, op.range, op.replace);
            @memcpy(self.buf[0..new.len], new);
            self.len = new.len;
        }
        self.cursor = op.cursor;
        self.mark = op.mark;
    }
};

fn nav(dx: i32, unit: core.DeltaUnit, flags: core.EventFlags) Event {
    return .{ .kind = .navigate, .delta_2s32 = .{ .x = dx, .y = 0 }, .delta_unit = unit, .flags = flags };
}

fn edit(dx: i32, unit: core.DeltaUnit, flags: core.EventFlags) Event {
    return .{ .kind = .edit, .delta_2s32 = .{ .x = dx, .y = 0 }, .delta_unit = unit, .flags = flags };
}

test "core: typing inserts at the cursor and replaces a selection" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var l: Line = .init("abcd", 2, 2);
    try l.apply(arena, .{ .kind = .text, .string = "xy" });
    // cspell:ignore abxycd
    try testing.expectEqualStrings("abxycd", l.text());
    try testing.expectEqual(@as(u64, 4), l.cursor);
    try testing.expectEqual(@as(u64, 4), l.mark);

    l = .init("abcd", 3, 1);
    try l.apply(arena, .{ .kind = .text, .string = "Z" });
    try testing.expectEqualStrings("aZd", l.text());
    try testing.expectEqual(@as(u64, 2), l.cursor);
}

test "core: deleting a character, a word and a selection" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const del = flag.delete | flag.zero_delta_on_select;

    // backspace and delete
    var l: Line = .init("abcd", 2, 2);
    try l.apply(arena, edit(-1, .char, del));
    try testing.expectEqualStrings("acd", l.text());
    try testing.expectEqual(@as(u64, 1), l.cursor);
    try l.apply(arena, edit(1, .char, del));
    try testing.expectEqualStrings("ad", l.text());
    try testing.expectEqual(@as(u64, 1), l.cursor);

    // at the start, backspace does nothing
    l = .init("ab", 0, 0);
    try l.apply(arena, edit(-1, .char, del));
    try testing.expectEqualStrings("ab", l.text());

    // a selection goes whatever the delta
    l = .init("abcdef", 4, 1);
    try l.apply(arena, edit(-1, .char, del));
    try testing.expectEqualStrings("aef", l.text());
    try testing.expectEqual(@as(u64, 1), l.cursor);
    try testing.expectEqual(@as(u64, 1), l.mark);

    // ctrl+backspace takes the word before the cursor
    l = .init("foo bar", 7, 7);
    try l.apply(arena, edit(-1, .word, del));
    try testing.expectEqualStrings("foo ", l.text());
}

test "core: moving by character, word and line" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var l: Line = .init("foo bar baz", 0, 0);
    try l.apply(arena, nav(1, .char, 0));
    try testing.expectEqual(@as(u64, 1), l.cursor);
    try l.apply(arena, nav(-5, .char, 0));
    try testing.expectEqual(@as(u64, 0), l.cursor);

    try l.apply(arena, nav(1, .word, 0));
    try testing.expectEqual(@as(u64, 3), l.cursor);
    try l.apply(arena, nav(1, .word, 0));
    try testing.expectEqual(@as(u64, 7), l.cursor);
    try l.apply(arena, nav(-1, .word, 0));
    try testing.expectEqual(@as(u64, 4), l.cursor);
    try l.apply(arena, nav(-1, .word, 0));
    try testing.expectEqual(@as(u64, 0), l.cursor);

    // home goes to the first non-space, then to the start; end to the end
    l = .init("  abc", 4, 4);
    try l.apply(arena, nav(-1, .line, 0));
    try testing.expectEqual(@as(u64, 2), l.cursor);
    try l.apply(arena, nav(-1, .line, 0));
    try testing.expectEqual(@as(u64, 0), l.cursor);
    try l.apply(arena, nav(1, .line, 0));
    try testing.expectEqual(@as(u64, 5), l.cursor);
    try testing.expectEqual(@as(u64, 5), l.mark);
}

test "core: selecting keeps the mark; a move collapses to a side" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var l: Line = .init("hello world", 2, 2);
    try l.apply(arena, nav(1, .char, flag.keep_mark));
    try l.apply(arena, nav(1, .word, flag.keep_mark));
    try testing.expectEqual(@as(u64, 5), l.cursor);
    try testing.expectEqual(@as(u64, 2), l.mark);

    // left with a selection goes to its start, right to its end
    const pick = flag.zero_delta_on_select | flag.pick_select_side;
    var left = l;
    try left.apply(arena, nav(-1, .char, pick));
    try testing.expectEqual(@as(u64, 2), left.cursor);
    try testing.expectEqual(@as(u64, 2), left.mark);
    var right = l;
    right.cursor = 2;
    right.mark = 5;
    try right.apply(arena, nav(1, .char, pick));
    try testing.expectEqual(@as(u64, 5), right.cursor);

    // select all
    l = .init("hello", 2, 2);
    try l.apply(arena, nav(-1, .whole, 0));
    try l.apply(arena, nav(1, .whole, flag.keep_mark));
    try testing.expectEqual(@as(u64, 5), l.cursor);
    try testing.expectEqual(@as(u64, 0), l.mark);
}

test "core: copy takes the selection, cut deletes it, paste inserts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var l: Line = .init("abcdef", 4, 1);
    try l.apply(arena, edit(0, .char, flag.copy | flag.keep_mark));
    try testing.expectEqualStrings("bcd", l.copied);
    try testing.expectEqualStrings("abcdef", l.text());
    try testing.expectEqual(@as(u64, 4), l.cursor);
    try testing.expectEqual(@as(u64, 1), l.mark);

    try l.apply(arena, edit(0, .char, flag.copy | flag.delete));
    try testing.expectEqualStrings("bcd", l.copied);
    try testing.expectEqualStrings("aef", l.text());

    try l.apply(arena, .{ .kind = .text, .flags = flag.paste, .string = "bcd" });
    try testing.expectEqualStrings("abcdef", l.text());
    try testing.expectEqual(@as(u64, 4), l.cursor);
}

test "core: a range replaced in a string" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("aXYd", try core.pushStringReplaceRange(arena, "abcd", .{ .min = 1, .max = 3 }, "XY"));
    try testing.expectEqualStrings("abcdZ", try core.pushStringReplaceRange(arena, "abcd", .{ .min = 4, .max = 9 }, "Z"));
    // a range starting past the end starts at 0 and ends at the end
    try testing.expectEqualStrings("Z", try core.pushStringReplaceRange(arena, "abcd", .{ .min = 5, .max = 5 }, "Z"));
}

test "core: a character of several bytes or code points is one" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const thumb = "\u{1f44d}\u{1f3fd}";
    var l: Line = .init("a\u{e9}" ++ thumb, 0, 0);
    for ([_]u64{ 1, 3, 3 + thumb.len, 3 + thumb.len }) |want| {
        try l.apply(arena.allocator(), nav(1, .char, 0));
        try testing.expectEqual(want, l.cursor);
    }
    try l.apply(arena.allocator(), edit(-1, .char, flag.delete));
    try testing.expectEqualStrings("a\u{e9}", l.text());
    try l.apply(arena.allocator(), edit(-1, .char, flag.delete));
    try testing.expectEqualStrings("a", l.text());
}
