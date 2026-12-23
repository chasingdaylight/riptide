//! Text operations: what an edit, navigation or text event does to a single
//! line with a cursor and a mark (the selection's other end), as a range to
//! replace, the text to replace it with, the text to copy and the new
//! cursor and mark. Offsets are bytes; unlike the reference, whose character
//! is a byte, a character is all the bytes shown as one (rstd's
//! `text.clusters`).
//!
//! After `UI_TxtOp`, `ui_char_is_scan_boundary`,
//! `ui_scanned_column_from_column`, `ui_single_line_txt_op_from_event` and
//! `ui_push_string_replace_range` (`src/ui/ui_core.h`, `ui_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const clusters = @import("rstd").text.clusters;
const base = @import("base.zig");
const event = @import("event.zig");

const Allocator = std.mem.Allocator;
const RangeU64 = base.RangeU64;
const flag = event.event_flag;

/// `UI_TxtOp`
pub const TxtOp = struct {
    replace: []const u8 = "",
    copy: []const u8 = "",
    range: RangeU64 = .{},
    cursor: u64 = 0,
    mark: u64 = 0,
};

/// A letter, digit or underscore (`ui_char_is_scan_boundary`).
pub fn charIsScanBoundary(c: u8) bool {
    return std.ascii.isAlphabetic(c) or std.ascii.isDigit(c) or c == '_';
}

/// The 1-based column a word move from `start_column` toward `side` stops
/// at (`ui_scanned_column_from_column`).
pub fn scannedColumnFromColumn(string: []const u8, start_column: i64, side: base.Side) i64 {
    const size: i64 = @intCast(string.len);
    const delta: i64 = if (side == .max) 1 else -1;
    var found_text = false;
    var found_non_space = false;
    var col = start_column + @min(delta, 0);
    while (1 <= col and col <= size + 1) : (col += delta) {
        const byte: u8 = if (col <= size) string[@intCast(col - 1)] else 0;
        const is_non_space = !std.ascii.isWhitespace(byte);
        const is_name = charIsScanBoundary(byte);
        if ((side == .min and col == 1) or
            (side == .max and col == size + 1) or
            (found_non_space and !is_non_space) or
            (found_text and !is_name))
        {
            return col + @intFromBool(side == .min and col != 1);
        } else if (!found_text and is_name) {
            found_text = true;
        } else if (!found_non_space and is_non_space) {
            found_non_space = true;
        }
    }
    return start_column;
}

/// What `ev` does to `string`, the part `cursor_range` of a buffer, with
/// `cursor` and `mark` offsets into the buffer
/// (`ui_single_line_txt_op_from_event`). `replace` is copied into `arena`;
/// `copy` is a slice of `string`.
pub fn singleLineTxtOpFromEvent(arena: Allocator, ev: *const event.Event, string: []const u8, cursor_range: RangeU64, cursor: u64, mark: u64) Allocator.Error!TxtOp {
    const rel: i64 = @intCast(cursor - cursor_range.min);
    const size: i64 = @intCast(string.len);
    var next_cursor: u64 = cursor;
    var next_mark: u64 = mark;
    var range: RangeU64 = .{};
    var replace: []const u8 = "";
    var copy: []const u8 = "";
    var delta: event.PointI32 = ev.delta_2s32;
    const original_delta = delta;

    // the delta in bytes, by its unit
    if (ev.delta_unit) |unit| switch (unit) {
        .char => delta.x = @intCast(charsFrom(string, @intCast(@min(rel, size)), delta.x) - rel),
        .word => {
            const side: base.Side = if (delta.x > 0) .max else .min;
            delta.x = @intCast(scannedColumnFromColumn(string, rel + 1, side) - 1 - rel);
        },
        .line, .whole, .page => {
            var first_nonspace: i64 = 0;
            for (string, 0..) |c, i| {
                if (!std.ascii.isWhitespace(c)) {
                    first_nonspace = @intCast(i);
                    break;
                }
            }
            const home: i64 = if (rel == first_nonspace) 0 else first_nonspace;
            delta.x = @intCast(if (delta.x > 0) size - rel else home - rel);
        },
    };

    const zero_on_select = ev.flags & flag.zero_delta_on_select != 0;
    if (cursor != mark and zero_on_select) delta = .zero;

    if (cursor == mark or !zero_on_select) {
        const lo: i64 = -@as(i64, @intCast(next_cursor - cursor_range.min));
        const hi: i64 = @as(i64, @intCast(cursor_range.max)) - @as(i64, @intCast(next_cursor));
        const d = @min(@max(@as(i64, delta.x), lo), hi);
        next_cursor = @intCast(@as(i64, @intCast(next_cursor)) + d);
    }

    if (ev.flags & flag.cap_at_line != 0) {
        next_cursor = std.math.clamp(next_cursor, cursor_range.min, cursor_range.max + 1);
    }

    // a selection collapses to the side the delta points to
    if (cursor != mark and ev.flags & flag.pick_select_side != 0) {
        if (original_delta.x < 0 or original_delta.y < 0) {
            next_cursor = @min(cursor, mark);
            next_mark = next_cursor;
        } else if (original_delta.x > 0 or original_delta.y > 0) {
            next_cursor = @max(cursor, mark);
            next_mark = next_cursor;
        }
    }

    if (ev.flags & flag.copy != 0) {
        copy = substr(string, .of(cursor - cursor_range.min, mark - cursor_range.min));
    }

    if (ev.flags & flag.delete != 0) {
        range = .of(next_cursor, next_mark);
        next_cursor = range.min;
        next_mark = range.min;
    }

    if (ev.flags & flag.keep_mark == 0) next_mark = next_cursor;

    if (ev.string.len != 0) {
        range = .of(cursor, mark);
        replace = try arena.dupe(u8, ev.string);
        next_cursor = range.min + ev.string.len;
        next_mark = next_cursor;
    }

    return .{ .replace = replace, .copy = copy, .range = range, .cursor = next_cursor, .mark = next_mark };
}

/// Where `n` characters after `at` in `string` end, or before it begin.
fn charsFrom(string: []const u8, at: usize, n: i32) i64 {
    var o = at;
    for (0..@abs(n)) |_| o = if (n > 0) o + clusters.first(string[o..]) else clusters.before(string, o);
    return @intCast(o);
}

/// `string` with `range` replaced by `replace`, in `arena`; a range past
/// the string's end is clamped, one starting past it starts at 0
/// (`ui_push_string_replace_range`).
pub fn pushStringReplaceRange(arena: Allocator, string: []const u8, range: RangeU64, replace: []const u8) Allocator.Error![]u8 {
    var r = range;
    if (r.min > string.len) r.min = 0;
    if (r.max > string.len) r.max = string.len;
    const min: usize = @intCast(r.min);
    const max: usize = @intCast(@max(r.max, r.min));
    return std.mem.concat(arena, u8, &.{ string[0..min], replace, string[max..] });
}

/// `str8_substr`: the part of `s` in `r`, clamped to its end.
fn substr(s: []const u8, r: RangeU64) []const u8 {
    const lo: usize = @intCast(@min(r.min, s.len));
    const hi: usize = @intCast(@min(r.max, s.len));
    return s[lo..hi];
}
