//! What the interface's navigation, edit and text events do to a buffer
//! with several selections: each selection moves, deletes, copies or takes
//! text as the reference's code view and line edit do for one, and the
//! edits of all of them are one step of the buffer's history.
//!
//! After the event loop of `rd_code_view_build`
//! (`src/raddbg/raddbg_views.c`) and `ui_single_line_txt_op_from_event`
//! (`src/ui/ui_core.c`), commit d33d0a49 of EpicGames/raddebugger; MIT,
//! Copyright (c) Epic Games Tools. The reference skips edits, its view
//! being read-only; they are made here as its line edit makes them.

const std = @import("std");
const text = @import("rstd").text;
const core = @import("../core/__root__.zig");
const highlight = @import("highlight.zig");
const motion = @import("motion.zig");

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Range = text.Range;
const Selection = text.Selection;
const f = core.event_flag;

pub const Options = struct {
    motion: motion.Context = .{},
    /// What a tab key puts in, and one level of indentation.
    indent: []const u8 = "    ",
    read_only: bool = false,
    /// The language's indentation of a new line, where it knows one.
    indenter: ?highlight.Indenter = null,
};

pub const Result = struct {
    /// The selections' text, for the clipboard.
    copy: ?[]const u8 = null,
    /// The text or the selections changed.
    moved: bool = false,
    edited: bool = false,
};

pub const Error = text.EditError;

/// Whether `ev` is one the editor takes.
pub fn takes(ev: *const core.Event) bool {
    return ev.kind == .navigate or ev.kind == .edit or ev.kind == .text or
        (ev.kind == .press and ev.slot == .cancel);
}

/// Applies `ev` to `buf`, in `arena`.
pub fn apply(arena: Allocator, buf: *Buffer, ev: *const core.Event, opts: Options) Error!Result {
    if (ev.kind == .press) return collapse(buf);
    // Tab and Shift+Tab (`move_next`, `move_prev`) indent and outdent
    if (ev.kind == .navigate and ev.flags & f.secondary != 0 and ev.flags & f.explicit_directional == 0 and ev.delta_unit == .char) {
        if (opts.read_only) return .{};
        return indent(arena, buf, ev.delta_2s32.y < 0, opts);
    }
    const selections = try arena.dupe(Selection, buf.selections.items);
    const news = try arena.alloc(Selection, selections.len);
    var reps: std.ArrayList(Rep) = .empty;
    var copied: std.ArrayList(u8) = .empty;
    const move = motion.fromEvent(ev);
    const vertical = if (move) |m| switch (m) {
        .up, .down, .page_up, .page_down => true,
        else => false,
    } else false;
    for (selections, news, 0..) |s, *n, i| {
        var cur = s.cursor;
        var mark = s.mark;
        var goal: ?u64 = if (vertical) s.goal else null;
        const has = cur != mark;
        if (move) |m| if (!(has and ev.flags & f.zero_delta_on_select != 0)) {
            const t = try motion.target(arena, buf, cur, goal, m, opts.motion);
            cur = t.offset;
            goal = t.goal;
        };
        if (has and move != null and ev.flags & f.pick_select_side != 0) {
            const back = ev.delta_2s32.x < 0 or ev.delta_2s32.y < 0;
            cur = if (back) s.range().min else s.range().max;
            mark = cur;
            goal = null;
        }
        if (ev.flags & f.copy != 0 and has) {
            if (copied.items.len != 0) try copied.appendSlice(arena, buf.format.line_ending.bytes());
            const part = try buf.slice(arena, s.range());
            try copied.appendSlice(arena, part);
        }
        if (ev.flags & f.delete != 0 and !opts.read_only) {
            const r = Range.of(cur, mark);
            if (r.max > r.min) try reps.append(arena, .{ .range = r, .text = "", .sel = i });
            cur = r.min;
            mark = r.min;
        }
        if (ev.flags & f.keep_mark == 0) mark = cur;
        if (ev.string.len != 0 and !opts.read_only) {
            try reps.append(arena, .{ .range = s.range(), .text = try typed(arena, buf, ev, s.range().min, opts), .sel = i });
            cur = s.range().min;
            mark = cur;
        }
        n.* = .{ .cursor = cur, .mark = mark, .goal = goal };
    }
    var result: Result = .{ .copy = if (copied.items.len != 0) copied.items else null };
    if (reps.items.len == 0) {
        if (move != null) buf.closeStep();
        for (news, selections) |n, s| result.moved = result.moved or n.cursor != s.cursor or n.mark != s.mark;
        // a move keeps its goal column even where the cursor stays
        if (result.moved or move != null) try buf.setSelections(news, buf.primary);
        return result;
    }
    try commit(arena, buf, news, reps.items, kindOf(ev, selections));
    result.moved = true;
    result.edited = true;
    return result;
}

/// A replacement and the selection it is for.
const Rep = struct { range: Range, text: []const u8, sel: usize };

/// The text an event puts in: pasted text with the buffer's line endings,
/// a new line with the language's indentation or that of the line it breaks.
fn typed(arena: Allocator, buf: *const Buffer, ev: *const core.Event, at: u64, opts: Options) Allocator.Error![]const u8 {
    if (std.mem.eql(u8, ev.string, "\n")) {
        if (opts.indenter) |ind| if (try ind.indent(ind.ctx, arena, buf, at, opts.indent)) |lead| {
            return std.mem.concat(arena, u8, &.{ buf.format.line_ending.bytes(), lead });
        };
        const line = buf.lineRange(buf.lineOf(at));
        var end = line.min;
        while (end < at and (buf.byteAt(end) == ' ' or buf.byteAt(end) == '\t')) end += 1;
        const lead = try buf.slice(arena, .{ .min = line.min, .max = end });
        return std.mem.concat(arena, u8, &.{ buf.format.line_ending.bytes(), lead });
    }
    if (std.mem.findAny(u8, ev.string, "\r\n") != null) return text.format.withLineEndings(arena, ev.string, buf.format.line_ending);
    return ev.string;
}

/// Typing joins typing, and deleting a character joins deleting.
fn kindOf(ev: *const core.Event, selections: []const Selection) text.History.Kind {
    for (selections) |s| if (!s.isEmpty()) return .other;
    if (ev.string.len != 0 and ev.flags & f.paste == 0 and std.mem.findAny(u8, ev.string, "\r\n") == null) return .typing;
    if (ev.flags & f.delete != 0 and ev.delta_unit == .char) return .deleting;
    return .other;
}

/// Makes `reps` as one edit, the selections `news` moved with the text and
/// each one replaced put after its text.
fn commit(arena: Allocator, buf: *Buffer, news: []Selection, reps_in: []Rep, kind: text.History.Kind) Error!void {
    // ranges that overlap (two cursors deleting toward each other) become one
    std.mem.sort(Rep, reps_in, {}, struct {
        fn lt(_: void, a: Rep, b: Rep) bool {
            return a.range.min < b.range.min;
        }
    }.lt);
    var merged: std.ArrayList(text.Replacement) = .empty;
    const of_sel = try arena.alloc(?usize, news.len);
    @memset(of_sel, null);
    for (reps_in) |r| {
        if (merged.items.len != 0) {
            const last = &merged.items[merged.items.len - 1];
            if (r.range.min < last.range.max or (r.range.min == last.range.max and r.range.len() == 0 and last.range.len() == 0)) {
                last.range.max = @max(last.range.max, r.range.max);
                of_sel[r.sel] = merged.items.len - 1;
                continue;
            }
        }
        try merged.append(arena, .{ .range = r.range, .text = r.text });
        of_sel[r.sel] = merged.items.len - 1;
    }
    const reps = merged.items;
    // where each replacement starts once the ones before it are made
    const starts = try arena.alloc(u64, reps.len);
    var delta: i64 = 0;
    for (reps, starts) |r, *s| {
        s.* = @intCast(@as(i64, @intCast(r.range.min)) + delta);
        delta += @as(i64, @intCast(r.text.len)) - @as(i64, @intCast(r.range.len()));
    }
    for (news, of_sel) |*n, j| {
        if (j) |k| {
            const at = starts[k] + reps[k].text.len;
            n.* = .{ .cursor = at, .mark = at };
        } else {
            n.cursor = mapThrough(n.cursor, reps, starts);
            n.mark = mapThrough(n.mark, reps, starts);
        }
    }
    try buf.edit(reps, news, buf.primary, kind);
}

/// `offset` in the text once `reps` are made.
fn mapThrough(offset: u64, reps: []const text.Replacement, starts: []const u64) u64 {
    var i = reps.len;
    while (i > 0) {
        i -= 1;
        const r = reps[i];
        if (offset >= r.range.max) return offset - r.range.max + starts[i] + r.text.len;
        if (offset > r.range.min) return starts[i];
    }
    return offset;
}

/// Esc with several selections keeps the primary one alone.
fn collapse(buf: *Buffer) Error!Result {
    if (buf.selections.items.len < 2) return .{};
    const p = buf.primarySelection();
    try buf.setSelections(&.{p}, 0);
    return .{ .moved = true };
}

/// Tab: the indent at each cursor, or before each line a selection
/// touches; Shift+Tab: one level less before each line touched.
fn indent(arena: Allocator, buf: *Buffer, out: bool, opts: Options) Error!Result {
    const selections = buf.selections.items;
    var all_empty = true;
    for (selections) |s| all_empty = all_empty and s.isEmpty();
    var reps: std.ArrayList(Rep) = .empty;
    if (all_empty and !out) {
        for (selections, 0..) |s, i| try reps.append(arena, .{ .range = s.range(), .text = opts.indent, .sel = i });
        const news = try arena.dupe(Selection, selections);
        try commit(arena, buf, news, reps.items, .other);
        return .{ .moved = true, .edited = true };
    }
    // a level of spaces is the indent's, or a tab's columns when it is a tab
    const level: u64 = if (std.mem.eql(u8, opts.indent, "\t")) opts.motion.tab_width else opts.indent.len;
    var last_row: ?u64 = null;
    for (selections) |s| {
        const r = s.range();
        var row = buf.lineOf(r.min);
        // a selection ending at a line's start does not touch that line
        const end_row = if (r.max > r.min and buf.lineStart(buf.lineOf(r.max)) == r.max) buf.lineOf(r.max) - 1 else buf.lineOf(r.max);
        while (row <= end_row) : (row += 1) {
            if (last_row) |l| if (row <= l) continue;
            last_row = row;
            const line = buf.lineRange(row);
            if (out) {
                var e = line.min;
                if (e < line.max and buf.byteAt(e) == '\t') {
                    e += 1;
                } else {
                    while (e < line.max and e - line.min < level and buf.byteAt(e) == ' ') e += 1;
                }
                if (e > line.min) try reps.append(arena, .{ .range = .{ .min = line.min, .max = e }, .text = "", .sel = 0 });
            } else if (line.max > line.min) {
                try reps.append(arena, .{ .range = .{ .min = line.min, .max = line.min }, .text = opts.indent, .sel = 0 });
            }
        }
    }
    if (reps.items.len == 0) return .{};
    var plain: std.ArrayList(text.Replacement) = .empty;
    for (reps.items) |r| try plain.append(arena, .{ .range = r.range, .text = r.text });
    // the selections move with the text, a selection's start staying at its line's start
    try buf.edit(plain.items, null, buf.primary, .other);
    return .{ .moved = true, .edited = true };
}
