//! Where a cursor goes in a buffer for each kind of move: by character,
//! word, line end, row (keeping a goal column), paragraph, page, or to an
//! end of the text.
//!
//! After the multi-line navigation of `rd_code_view_build`
//! (`src/raddbg/raddbg_views.c`) and the word scan of
//! `ui_scanned_column_from_column` (`src/ui/ui_core.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Unlike
//! the reference, a character is a UTF-8 sequence, and a goal column counts
//! characters with tabs to their stops.

const std = @import("std");
const text = @import("rstd").text;
const core = @import("../core/__root__.zig");

const Buffer = text.Buffer;
const Range = text.Range;

pub const Move = enum {
    left,
    right,
    word_left,
    word_right,
    up,
    down,
    paragraph_up,
    paragraph_down,
    page_up,
    page_down,
    home,
    end,
    start,
    finish,
};

/// What moves depend on besides the text.
pub const Context = struct {
    /// Rows a page move goes.
    page_rows: u64 = 20,
    /// Columns between tab stops.
    tab_width: u64 = 4,
};

pub const Target = struct {
    offset: u64,
    /// The goal column for the next move up or down.
    goal: ?u64 = null,
};

/// The move a navigation or edit event asks for, if any.
pub fn fromEvent(ev: *const core.Event) ?Move {
    const unit = ev.delta_unit orelse return null;
    const d = ev.delta_2s32;
    return switch (unit) {
        .char => if (d.x < 0) .left else if (d.x > 0) .right else if (d.y < 0) .up else if (d.y > 0) .down else null,
        .word => if (d.x < 0) .word_left else if (d.x > 0) .word_right else if (d.y < 0) .paragraph_up else if (d.y > 0) .paragraph_down else null,
        .line => if (d.x < 0) .home else if (d.x > 0) .end else null,
        .page => if (d.y < 0) .page_up else if (d.y > 0) .page_down else null,
        .whole => if (d.x < 0 or d.y < 0) .start else if (d.x > 0 or d.y > 0) .finish else null,
    };
}

/// Where the cursor at `from`, with `goal`, goes for `move`.
pub fn target(buf: *const Buffer, from: u64, goal: ?u64, move: Move, ctx: Context) Target {
    const row = buf.lineOf(from);
    const line = buf.lineRange(row);
    const last = buf.lineCount() - 1;
    return switch (move) {
        // past a line's end to the next line's start, and back
        .left => .{ .offset = if (from <= line.min and row > 0) buf.lineRange(row - 1).max else buf.prevChar(from) },
        .right => .{ .offset = if (from >= line.max and row < last) buf.lineStart(row + 1) else buf.nextChar(from) },
        .word_left => .{ .offset = if (from <= line.min and row > 0) buf.lineRange(row - 1).max else wordStep(buf, line, from, .min) },
        .word_right => .{ .offset = if (from >= line.max and row < last) buf.lineStart(row + 1) else wordStep(buf, line, from, .max) },
        .up, .down, .page_up, .page_down => vertical(buf, from, row, goal, move, ctx),
        .paragraph_up, .paragraph_down => .{ .offset = paragraph(buf, row, move == .paragraph_down) },
        .home => .{ .offset = home(buf, line, from) },
        .end => .{ .offset = line.max },
        .start => .{ .offset = 0 },
        .finish => .{ .offset = buf.len() },
    };
}

/// A move up or down by rows to the goal column, or the column of `from`.
fn vertical(buf: *const Buffer, from: u64, row: u64, goal: ?u64, move: Move, ctx: Context) Target {
    const col = goal orelse columnOf(buf, from, ctx.tab_width);
    const last = buf.lineCount() - 1;
    const to: u64 = switch (move) {
        // the first and last rows stay, as in the reference
        .up => if (row == 0) return .{ .offset = from, .goal = col } else row - 1,
        .down => if (row == last) return .{ .offset = from, .goal = col } else row + 1,
        .page_up => row -| ctx.page_rows,
        .page_down => @min(last, row + ctx.page_rows),
        else => row,
    };
    return .{ .offset = offsetOfColumn(buf, to, col, ctx.tab_width), .goal = col };
}

/// The start of the next or previous blank line, or an end of the text
/// ("movement down (chunk)" and "up").
fn paragraph(buf: *const Buffer, row: u64, down: bool) u64 {
    const last = buf.lineCount() - 1;
    var r = row;
    while (if (down) r < last else r > 0) {
        r = if (down) r + 1 else r - 1;
        if (isBlank(buf, buf.lineRange(r))) return buf.lineRange(r).max;
    }
    return if (down) buf.len() else 0;
}

fn isBlank(buf: *const Buffer, line: Range) bool {
    var o = line.min;
    while (o < line.max) : (o += 1) if (!std.ascii.isWhitespace(buf.byteAt(o))) return false;
    return true;
}

/// The line's first character that is not a space, or its start when the
/// cursor is there already.
fn home(buf: *const Buffer, line: Range, from: u64) u64 {
    var first = line.min;
    while (first < line.max and std.ascii.isWhitespace(buf.byteAt(first))) first += 1;
    if (first == line.max) first = line.min;
    return if (from == first) line.min else first;
}

/// The end of a word move along the line, as the reference scans: past
/// spaces, then past a name or a run of other characters.
fn wordStep(buf: *const Buffer, line: Range, from: u64, side: core.Side) u64 {
    var o = from;
    if (side == .max) {
        while (o < line.max and std.ascii.isWhitespace(buf.byteAt(o))) o += 1;
        if (o < line.max and core.charIsScanBoundary(buf.byteAt(o))) {
            while (o < line.max and core.charIsScanBoundary(buf.byteAt(o))) o += 1;
        } else {
            while (o < line.max and !std.ascii.isWhitespace(buf.byteAt(o)) and !core.charIsScanBoundary(buf.byteAt(o))) o += 1;
        }
        return @max(o, buf.nextChar(from));
    }
    while (o > line.min and std.ascii.isWhitespace(buf.byteAt(o - 1))) o -= 1;
    if (o > line.min and core.charIsScanBoundary(buf.byteAt(o - 1))) {
        while (o > line.min and core.charIsScanBoundary(buf.byteAt(o - 1))) o -= 1;
    } else {
        while (o > line.min and !std.ascii.isWhitespace(buf.byteAt(o - 1)) and !core.charIsScanBoundary(buf.byteAt(o - 1))) o -= 1;
    }
    return @min(o, buf.prevChar(from));
}

/// The column of `offset` on its line: characters, a tab going to the
/// next stop.
pub fn columnOf(buf: *const Buffer, offset: u64, tab_width: u64) u64 {
    const line = buf.lineRange(buf.lineOf(offset));
    var col: u64 = 0;
    var o = line.min;
    while (o < @min(offset, line.max)) : (o = buf.nextChar(o)) col = nextColumn(buf.byteAt(o), col, tab_width);
    return col;
}

/// The offset on `row` at column `col`, or the line's end before it.
pub fn offsetOfColumn(buf: *const Buffer, row: u64, col: u64, tab_width: u64) u64 {
    const line = buf.lineRange(row);
    var c: u64 = 0;
    var o = line.min;
    while (o < line.max) : (o = buf.nextChar(o)) {
        const next = nextColumn(buf.byteAt(o), c, tab_width);
        if (next > col) return if (next - col <= col - c) buf.nextChar(o) else o;
        c = next;
    }
    return line.max;
}

fn nextColumn(byte: u8, col: u64, tab_width: u64) u64 {
    if (byte == '\t' and tab_width != 0) return (col / tab_width + 1) * tab_width;
    return col + 1;
}
