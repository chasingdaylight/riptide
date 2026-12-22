//! The Memory view's keyboard: the cursor and the mark moved by cells,
//! words, rows and pages, the selection copied as hexadecimal text, text
//! of hexadecimal bytes pasted, Delete writing zeros, and a byte typed as
//! two hexadecimal digits. Ported from "take keyboard controls" of
//! `RD_VIEW_UI_FUNCTION_DEF(memory)` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! Each event acts at the cursor it leaves, where the reference's act at
//! the frame's first; a character that is not a hexadecimal digit types
//! nothing.
// cspell:ignore vaddr

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const ef = core.event_flag;
const Range = eval.core.Range;

/// The most bytes copied or pasted at once.
const max_bytes = 1 << 20;

/// The cursor, the mark and a byte half typed.
pub const Cursor = struct {
    cursor: u64 = 0,
    mark: u64 = 0,
    editing: bool = false,
    first_digit: u8 = 0,
};

pub const Params = struct {
    num_columns: u64,
    cursor_size: u64,
    allow_edits: bool,
    /// The rows a page moves; the reference's four.
    page_rows: i64 = 4,
};

/// What an event did beside moving the cursor.
pub const Taken = struct {
    taken: bool = false,
    /// Text for the clipboard.
    copied: ?[]const u8 = null,
    /// What could not be done.
    failure: ?[]const u8 = null,
};

/// The bytes between the cursor and the mark, each `cursor_size` long.
pub fn selection(cur: Cursor, cursor_size: u64) Range {
    const lo = @min(cur.cursor, cur.mark);
    const hi = @max(cur.cursor, cur.mark);
    return .{ .min = lo, .max = hi + cursor_size };
}

/// `bytes` as the reference copies them: two digits each, a space between
/// bytes of a row and a line between rows, the first in the column of
/// `first_column`, counted from 1.
pub fn hexText(a: Allocator, bytes: []const u8, first_column: u64, num_columns: u64) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var column = first_column;
    for (bytes, 0..) |b, i| {
        try out.print(a, "{x:0>2}", .{b});
        if (i + 1 < bytes.len) try out.append(a, if (column + 1 <= num_columns) ' ' else '\n');
        column += 1;
        if (column > num_columns) column = 1;
    }
    return out.items;
}

/// Text of hexadecimal bytes between spaces and lines, as bytes.
fn parseBytes(a: Allocator, text: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.tokenizeAny(u8, text, " \r\n");
    while (it.next()) |piece| {
        if (out.items.len >= max_bytes) break;
        try out.append(a, std.fmt.parseInt(u8, piece, 16) catch 0);
    }
    return out.items;
}

fn writeFailed(t: *Taken) void {
    t.failure = "Could not successfully write to memory.";
}

/// Takes `ev` for the cursor of the memory of `space` from `view_min`,
/// reading and writing through `c`.
pub fn take(a: Allocator, c: *eval.Ctx, space: eval.core.Space, view_min: u64, cur: *Cursor, p: Params, ev: *const core.Event) Allocator.Error!Taken {
    var t: Taken = .{};
    var dx: i64 = 0;
    var dy: i64 = 0;
    var allow_move = true;
    const sel = selection(cur.*, p.cursor_size);

    if (ev.flags & ef.copy != 0) {
        const range: Range = .{ .min = sel.min, .max = @min(sel.max, sel.min + max_bytes) };
        const data = try a.alloc(u8, @intCast(range.len()));
        if (!c.spaceRead(space, data, null, range)) {
            t.failure = "Could not successfully read memory.";
        } else {
            t.copied = try hexText(a, data, 1 + (range.min -% view_min) % p.num_columns, p.num_columns);
        }
        t.taken = true;
    }
    if (p.allow_edits and ev.flags & ef.paste != 0) {
        const data = try parseBytes(a, ev.string);
        if (!c.spaceWrite(space, data, .{ .min = sel.min, .max = sel.min + data.len })) writeFailed(&t);
        t.taken = true;
        dx = @intCast(data.len);
    }
    if (p.allow_edits and ev.flags & ef.delete != 0) {
        if (!cur.editing) {
            const zeros = try a.alloc(u8, @intCast(@min(sel.len(), max_bytes)));
            @memset(zeros, 0);
            if (!c.spaceWrite(space, zeros, .{ .min = sel.min, .max = sel.min + zeros.len })) writeFailed(&t);
            if (cur.cursor != cur.mark) allow_move = false;
        } else {
            // a half-typed byte is let go
            cur.editing = false;
            allow_move = false;
        }
        t.taken = true;
    }
    if (p.allow_edits and ev.kind == .text and ev.string.len != 0 and ev.flags & ef.paste == 0) {
        const digit = ev.string[0];
        if (std.ascii.isHex(digit)) {
            t.taken = true;
            if (!cur.editing) {
                cur.editing = true;
                cur.first_digit = digit;
            } else {
                const byte = std.fmt.parseInt(u8, &.{ cur.first_digit, digit }, 16) catch 0;
                if (!c.spaceWrite(space, &.{byte}, .{ .min = cur.cursor, .max = cur.cursor + 1 })) writeFailed(&t);
                dx = 1;
                cur.editing = false;
            }
        }
    }

    // the cells a move goes by
    const d = ev.delta_2s32;
    if (allow_move) if (ev.delta_unit) |unit| switch (unit) {
        .char => {
            dx = @as(i64, d.x) * @as(i64, @intCast(p.cursor_size));
            dy = d.y;
        },
        .word => {
            if (d.x < 0) dx = -@as(i64, @intCast(p.cursor_size)) else if (d.x > 0) dx = @intCast(p.cursor_size);
        },
        .line, .page => {
            const col: i64 = @intCast(cur.cursor % p.num_columns);
            if (d.x < 0) dx = -col else if (d.x > 0) dx = @as(i64, @intCast(p.num_columns)) - 1 - col;
            if (d.y < 0) dy = -p.page_rows else if (d.y > 0) dy = p.page_rows;
        },
        .whole => {},
    };
    if (d.x != 0 or d.y != 0) t.taken = true;
    if (t.taken and ev.flags & ef.zero_delta_on_select != 0 and cur.cursor != cur.mark) {
        dx = 0;
        dy = 0;
    }
    var next = cur.cursor;
    if (t.taken) {
        const cols: i64 = @intCast(p.num_columns);
        dx = @max(dx, -@as(i64, @intCast(@min(next, std.math.maxInt(i64)))));
        dy = @max(dy, -@as(i64, @intCast(@min(next / p.num_columns, std.math.maxInt(i64)))));
        next = @bitCast(@as(i64, @bitCast(next)) +% dx +% dy *% cols);
    }
    if (allow_move and t.taken and ev.flags & ef.pick_select_side != 0 and cur.cursor != cur.mark) {
        next = if (d.x < 0 or d.y < 0) @min(cur.cursor, cur.mark) else @max(cur.cursor, cur.mark);
    }
    if (next != cur.cursor) cur.editing = false;
    cur.cursor = next;
    if (allow_move and t.taken and ev.flags & ef.keep_mark == 0) cur.mark = next;
    return t;
}
