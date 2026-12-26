//! An editor over a buffer: the keyboard's moves and edits for every
//! selection while it has the focus, the rows in view and no others built,
//! scroll bars, the wheel, the view following the cursor or centered on
//! it, and going to a line.
//!
//! After `rd_code_view_build` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! The reference's view is read-only, its scroll position the view's, and
//! its commands the program's: here the text is edited, the state is the
//! caller's, and find and go to line are asked for through the state.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");
const annotations = @import("annotations.zig");
const debug_margins = @import("debug_margins.zig");
const folds_mod = @import("folds.zig");
const highlight = @import("highlight.zig");
const keys = @import("keys.zig");
const margin = @import("margin.zig");
const notes_mod = @import("notes.zig");
const scroll_bar = @import("../widgets/scroll_bar.zig");
const slice_mod = @import("slice.zig");
const unusual_mod = @import("unusual.zig");
const wrap = @import("wrap.zig");

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const FStrList = rstd.rgl.drawlist.FStrList;
const PointF32 = core.PointF32;
const Range = text.Range;
const RangeI64 = core.RangeI64;
const flag = core.box_flag;
const fnt = rstd.rgl.font.cache;
const text = rstd.text;

/// What an editor keeps from frame to frame (`RD_CodeViewState` and the
/// view's scroll position).
pub const State = struct {
    scroll: core.ScrollPt2 = .{},
    center_cursor: bool = false,
    contain_cursor: bool = false,
    /// Jumps to the cursor instead of scrolling there, once.
    initial_center: bool = false,
    /// A row to go to, plus one; zero for none.
    goto_line: u64 = 0,
    /// With `goto_line`, the column to go to, in bytes from the line's start.
    goto_column: u64 = 0,
    /// The widest line seen, in pixels, for the horizontal scroll range.
    widest_px: f32 = 0,
    closed: folds_mod.Closed = .{},
    /// Where a drag with Alt began, for a column selection.
    column_from: ?text.Point = null,
};

pub const Params = struct {
    font: fnt.Tag,
    font_size: f32,
    /// Columns between tab stops.
    tab_width: u64 = 4,
    line_numbers: bool = true,
    /// The number each line shows in place of its own, by line from 0, 0
    /// for none (the Disassembly view's source lines); its own where empty.
    line_labels: []const u32 = &.{},
    highlighter: ?highlight.Highlighter = null,
    indenter: ?highlight.Indenter = null,
    folder: ?folds_mod.Folder = null,
    /// Text whose matches are marked.
    search: []const u8 = "",
    read_only: bool = false,
    indent: []const u8 = "    ",
    /// Notes on lines, in any order.
    notes: []const notes_mod.Note = &.{},
    /// Which characters outside plain ASCII, and invisible ones, are marked,
    /// with a tint and their lines with a dot in the margin; none for null.
    unusual: ?unusual_mod.Marking = null,
    /// The text's comments, strings and prose, for `unusual`; all of it is
    /// for null.
    prose: ?unusual_mod.Prose = null,
    /// The text as it was last saved, whose lines' differences from the text
    /// now are marked beside their numbers as changes not saved; and as it was
    /// opened, whose others are marked as changes saved.
    saved: ?*const text.Snapshot = null,
    opened: ?*const text.Snapshot = null,
    /// Wraps long lines at the view's width, which then scrolls only by
    /// lines and not across.
    wrap: bool = false,
    /// The debugger's marks, in its margins before the numbers; no margins
    /// for null.
    debug_marks: ?[]const debug_margins.Mark = null,
    /// Notes on lines, by line from 0, in a column before the numbers
    /// (`annotations.zig`); no column without any.
    annotations: []const annotations.Annotation = &.{},
};

pub const Result = struct {
    /// The text changed.
    edited: bool = false,
    /// The cursors moved, by the keyboard or the mouse.
    moved: bool = false,
    /// The editor was pressed.
    pressed: bool = false,
    /// The left button was let go over the text after a press on it.
    clicked: bool = false,
    /// Ctrl+Shift and the wheel ask for a larger (1) or smaller (-1) font.
    font_step: i2 = 0,
    /// Under the primary cursor, at the bottom of its line, in the last
    /// build's place of the editor, while it is in view: what floats at
    /// the cursor is put there.
    cursor_anchor: ?PointF32 = null,
    /// Where the mouse rests on the text, while no button is held.
    hover: ?Hover = null,
    /// A click in the debugger's margins.
    margin_click: ?debug_margins.Click = null,
};

pub const Hover = struct {
    off: u64,
    /// Under the mouse, at the bottom of its line.
    anchor: PointF32,
    /// The mouse's row: where its text begins, its first offset, its text
    /// and how it is drawn.
    row_x: f32,
    row_min: u64,
    row_text: []const u8,
    font: fnt.Tag,
    font_size: f32,
    tab_size: f32,

    /// The x of `off` on the mouse's row, in the window: the row's start
    /// for an offset before it, its end for one after.
    pub fn xOf(self: *const Hover, ui: *const core.State, off: u64) fnt.Error!f32 {
        const n = std.math.clamp(off, self.row_min, self.row_min + self.row_text.len) - self.row_min;
        return self.row_x + try slice_mod.width(ui, self.font, self.font_size, self.tab_size, self.row_text[0..@intCast(n)]);
    }
};

/// Builds the editor of `buf` in `dim`, the size of its place, keyed by
/// `string`. Panics on a broken invariant of the buffer's edits.
pub fn build(ui: *core.State, buf: *Buffer, st: *State, dim: PointF32, params: Params, string: []const u8) fnt.Error!Result {
    const arena = ui.buildArena();
    var result: Result = .{};
    const main_font_size = ui.bottom(.font_size);
    const size = params.font_size;
    const big_glyph = if (ui.font_cache) |c| try c.columnSize(params.font, size) else size / 2;
    const tab_px = big_glyph * @as(f32, @floatFromInt(params.tab_width));
    const metrics = if (ui.font_cache) |c| c.metrics(params.font, size) else rstd.rgl.font.cache.Metrics{};
    const line_height = @max(1, @ceil(metrics.lineHeight() * 1.5));
    const bar = @floor(main_font_size * 1.5);
    const area: PointF32 = .{ .x = @max(0, dim.x - bar), .y = @max(0, dim.y - bar) };
    const possible_rows: i64 = @as(i64, @intFromFloat(area.y / line_height)) + 1;
    const debug_w: f32 = if (params.debug_marks != null) debug_margins.width(big_glyph) else 0;
    const notes_w = annotations.width(params.annotations, big_glyph);
    // wrapped, the numbers are as wide as the last line's, and the rows' columns fit what is left
    const wrap_columns: u64 = if (!params.wrap or big_glyph <= 0) 0 else columns: {
        const room = area.x - numWidth(params, big_glyph, std.math.log10_int(buf.lineCount())) - 2 * debug_w - notes_w - 2 * size;
        break :columns @max(1, @as(u64, @intFromFloat(@max(0, room / big_glyph))));
    };
    // where the edits begin, for the closed folds to follow them
    const before = buf.primarySelection().range();
    const edit_row: ?u64 = if (buf.selections.items.len == 1) buf.lineOf(before.min) else null;

    // the scroll offsets settle toward their indices
    inline for (.{ &st.scroll.x, &st.scroll.y }) |pt| {
        if (pt.settle(ui.animation_info.scroll_animation_rate)) ui.is_animating = true;
    }

    // the keyboard
    var snap: [2]bool = .{ false, false };
    {
        _ = try ui.push(.focus_active, .on);
        defer _ = ui.pop(.focus_active);
        if (ui.isFocusActive()) {
            const opts: keys.Options = .{
                .motion = .{ .page_rows = @intCast(@max(1, possible_rows - 3)), .tab_width = params.tab_width, .wrap_columns = wrap_columns },
                .indent = params.indent,
                .read_only = params.read_only,
                .indenter = params.indenter,
            };
            var it: ?*core.EventNode = null;
            while (ui.nextEvent(it)) |n| {
                it = n;
                if (!keys.takes(&n.v)) continue;
                if (n.v.kind == .press and buf.selections.items.len < 2) continue;
                const r = keys.apply(arena, buf, &n.v, opts) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.RangeOutsideText, error.RangesOverlap => std.debug.panic("an editor's edit was out of order: {t}", .{err}),
                };
                if (r.copy) |c| ui.output.clipboard_text = c;
                result.edited = result.edited or r.edited;
                result.moved = result.moved or r.moved;
                ui.eatEvent(n);
                snap = .{ true, true };
            }
        }
    }

    // go to a line
    const target_first = st.scroll.y.idx;
    var goto_row: ?u64 = null;
    if (st.goto_line != 0) {
        const row = @min(st.goto_line - 1, buf.lineCount() - 1);
        st.goto_line = 0;
        const line = buf.lineRange(row);
        try buf.setSelections(&.{.at(line.min + @min(st.goto_column, line.len()))}, 0);
        st.goto_column = 0;
        goto_row = row;
    }

    // the folds, those a cursor moved into opened
    const given_folds = if (params.folder) |fo| try fo.folds(fo.ctx, arena, buf) else &.{};
    const all_folds = given_folds orelse &.{};
    st.closed.follow(buf, if (result.edited) edit_row else null);
    // those closed stay so until the folds are known
    if (given_folds) |list| st.closed.settle(list, buf);
    const hidden: folds_mod.Hidden = try .init(arena, all_folds, &st.closed);
    const total_rows: i64 = @intCast(hidden.rows(buf.lineCount()));
    if (goto_row) |line| {
        const row: i64 = @intCast(hidden.rowOf(line));
        st.center_cursor = !st.contain_cursor or row < target_first + 4 or target_first + possible_rows - 4 < row;
    }

    // the rows in view
    const whole_off: i64 = @intFromFloat(st.scroll.y.off);
    const first: i64 = std.math.clamp(st.scroll.y.idx + whole_off - @intFromBool(st.scroll.y.off < 0), 0, total_rows - 1);
    const last: i64 = std.math.clamp(st.scroll.y.idx + whole_off + possible_rows, 0, total_rows - 1);
    const lay = try wrap.layout(arena, buf, hidden, first, last, total_rows, @intCast(possible_rows + 1), wrap_columns, params.tab_width);
    const count = lay.ranges.len;
    const lines = lay.texts;
    const ranges = lay.ranges;
    const rows = lay.lines;
    const fstrs = try arena.alloc(FStrList, count);
    const marks = try arena.alloc(slice_mod.Mark, if (params.folder != null) count else 0);
    const severities = try arena.alloc(?notes_mod.Severity, if (params.notes.len != 0) count else 0);
    const underlines = try arena.alloc([]const notes_mod.Underline, severities.len);
    const unusual = try arena.alloc([]const text.unusual.Mark, if (params.unusual != null) count else 0);
    if (wrap_columns == 0) for (ranges) |r| {
        st.widest_px = @max(st.widest_px, @as(f32, @floatFromInt(r.len())) * big_glyph);
    };
    if (params.unusual) |marking| {
        const visible: Range = .{ .min = ranges[0].min, .max = ranges[count - 1].max };
        const prose = if (marking != .relaxed) &.{} else if (params.prose) |p| try p.ranges(p.ctx, arena, buf, visible) else &.{visible};
        for (unusual, lines, ranges) |*u, l, r| u.* = try unusual_mod.marks(arena, marking, l, r.min, prose);
    }
    const margins = try marginMarks(ui, buf, params, lay, unusual);
    if (marks.len != 0) for (marks, rows, lay.parts) |*mk, line, part| {
        mk.* = if (part != 0 or folds_mod.find(all_folds, line) == null) .none else if (st.closed.has(line)) .closed else .open;
    };
    {
        const visible: Range = .{ .min = ranges[0].min, .max = ranges[count - 1].max };
        const spans = if (params.highlighter) |h| try h.spans(h.ctx, arena, buf, visible) else &.{};
        const colors = try highlight.palette(ui);
        const fp: rstd.rgl.drawlist.FStrParams = .{ .font = params.font, .raster_flags = ui.top(.text_raster_flags), .color = colors[0], .size = size };
        for (lines, ranges, fstrs) |l, r, *fs| fs.* = try highlight.lineFstrs(arena, fp, &colors, l, r, spans);
        if (params.notes.len != 0) {
            const palette = try notes_mod.colors(ui);
            for (fstrs, rows, severities, underlines, lines, ranges, 0..) |*fs, line, *sev, *u, l, r, i| {
                // a wrapped line's messages after its last row
                if (!lay.continues(i)) try notes_mod.appendMessages(arena, fs, fp, &palette, params.notes, line);
                sev.* = notes_mod.worst(params.notes, line);
                u.* = if (wrap_columns == 0) try notes_mod.underlines(arena, params.notes, line, l) else u: {
                    const whole = buf.lineRange(line);
                    const all = try notes_mod.underlines(arena, params.notes, line, try buf.slice(arena, whole));
                    break :u try notes_mod.clip(arena, all, r.min - whole.min, r.max - whole.min);
                };
            }
        }
    }

    // the scroll ranges; none across while wrapping
    const line_size_x: i64 = if (wrap_columns != 0) @intFromFloat(area.x) else @intFromFloat(@max(@max(st.widest_px * 1.5, big_glyph * 120), area.x));
    const range_x: RangeI64 = .{ .min = 0, .max = line_size_x - @as(i64, @intFromFloat(area.x)) };
    const range_y: RangeI64 = .{ .min = 0, .max = total_rows - 1 };
    if (wrap_columns != 0) st.scroll.x = .{};
    const digits = if (params.line_labels.len != 0) std.math.log10_int(@max(1, std.mem.max(u32, params.line_labels))) else std.math.log10_int(if (wrap_columns != 0) buf.lineCount() else rows[count - 1] + 1);
    const line_num_width = numWidth(params, big_glyph, digits);
    const gutter = line_num_width + 2 * debug_w + notes_w;

    // the code area
    _ = try ui.setNext(.pref_width, .px(area.x, 1));
    _ = try ui.setNext(.pref_height, .px(area.y, 1));
    _ = try ui.setNext(.child_layout_axis, .y);
    const area_box = try ui.buildBoxFromString(flag.clip | flag.scroll | flag.allow_overflow_x | flag.allow_overflow_y, try std.mem.concat(arena, u8, &.{ "###code_area_", string }));
    {
        _ = try ui.push(.parent, area_box);
        defer _ = ui.pop(.parent);
        const off = st.scroll.y.off;
        area_box.view_off.x = @as(f32, @floatFromInt(st.scroll.x.idx)) + st.scroll.x.off;
        area_box.view_off.y = line_height * @rem(off, 1) + line_height * f(off < 0) - line_height * f(off == -1 and st.scroll.y.idx == 1);
        area_box.view_off_target = area_box.view_off;
        const sp: slice_mod.Params = .{
            .font = params.font,
            .font_size = size,
            .tab_size = tab_px,
            .line_height = line_height,
            .line_num_width = line_num_width,
            .margin_float_off = area_box.view_off.x,
            .text_max_width = @floatFromInt(line_size_x),
            .rows = rows,
            .parts = if (wrap_columns != 0) lay.parts else &.{},
            .marks = marks,
            .severities = severities,
            .underlines = underlines,
            .unusual = unusual,
            .margin = margins,
            .occurrence = try occurrence(arena, buf),
            .digits = digits + 1,
            .line_labels = params.line_labels,
            .lines = lines,
            .ranges = ranges,
            .fstrs = fstrs,
            .search = params.search,
            .column_from = &st.column_from,
            .tab_width = params.tab_width,
            .column_width = big_glyph,
            .debug = params.debug_marks,
            .margin_width = debug_w,
            .annotations = params.annotations,
            .annotation_width = notes_w,
        };
        _ = try ui.push(.focus_active, .on);
        defer _ = ui.pop(.focus_active);
        const sig = try slice_mod.slice(ui, buf, &sp, "code_slice");
        result.margin_click = sig.debug_click;
        if (sig.fold) |row| {
            st.closed.toggle(row);
            result.pressed = true;
            // a fold closed over the cursor takes it to its first line
            const fold = folds_mod.find(all_folds, row);
            const cursor_line = buf.lineOf(buf.primarySelection().cursor);
            if (fold) |fo| if (st.closed.has(row) and row < cursor_line and cursor_line <= fo.last) {
                try buf.setSelections(&.{.at(buf.lineRange(row).max)}, 0);
                result.moved = true;
            };
        }
        result.pressed = result.pressed or sig.base.pressed();
        result.clicked = sig.base.clicked();
        const held = !ui.activeKey(.left).isZero() or !ui.activeKey(.middle).isZero() or !ui.activeKey(.right).isZero();
        if (sig.base.hovering() and !held and count > 0) {
            const row_f = std.math.clamp(@floor((ui.mouse.y - sig.base.box.rect.min.y) / line_height), 0, @as(f32, @floatFromInt(count - 1)));
            result.hover = .{
                .off = sig.mouse_off,
                .anchor = .{ .x = ui.mouse.x, .y = sig.base.box.rect.min.y + (row_f + 1) * line_height },
                .row_x = sig.row_x,
                .row_min = sig.row_min,
                .row_text = sig.row_text,
                .font = params.font,
                .font_size = size,
                .tab_size = tab_px,
            };
        }
        if (sig.base.dragging()) {
            result.moved = true;
            if (!sig.base.box.rect.contains(ui.mouse)) st.contain_cursor = true else snap[0] = true;
        }
    }

    // the view follows the cursor
    const cursor = buf.primarySelection().cursor;
    const cursor_row: i64 = @intCast(hidden.rowOf(buf.lineOf(cursor)));
    if (st.contain_cursor) {
        st.contain_cursor = false;
        snap = .{ true, true };
    }
    if (st.center_cursor) {
        st.center_cursor = false;
        const adv = try cursorAdvance(ui, buf, cursor, params.font, size, tab_px);
        st.scroll.x.targetIdx(std.math.clamp(@as(i64, @intFromFloat(adv - area.x / 2)), range_x.min, range_x.max));
        st.scroll.y.targetIdx(std.math.clamp(cursor_row - @divTrunc(possible_rows, 2) + 2, range_y.min, range_y.max));
        snap = .{ false, false };
        if (st.initial_center) {
            st.scroll.x.off = 0;
            st.scroll.y.off = 0;
            st.initial_center = false;
        }
    }
    if (snap[0] and wrap_columns == 0) {
        const adv = try cursorAdvance(ui, buf, cursor, params.font, size, tab_px);
        const cursor_off: i64 = @intFromFloat(adv + gutter);
        const vis_min = st.scroll.x.idx;
        const vis_max = st.scroll.x.idx + @as(i64, @intFromFloat(area.x));
        const want_min = cursor_off - @as(i64, @intFromFloat(big_glyph * 4)) - @as(i64, @intFromFloat(gutter));
        const want_max = cursor_off + @as(i64, @intFromFloat(big_glyph * 4));
        const delta = @min(0, want_min - vis_min) + @max(0, want_max - vis_max);
        st.scroll.x.targetIdx(std.math.clamp(st.scroll.x.idx + delta, range_x.min, range_x.max));
    }
    if (snap[1]) {
        const want_min = @max(0, cursor_row - 4);
        const want_max = @max(0, cursor_row + 4);
        const top = std.math.clamp(target_first, 0, total_rows - 1);
        if (wrap_columns == 0) {
            const delta = @min(0, want_min - top) + @max(0, want_max - (top + possible_rows));
            st.scroll.y.targetIdx(std.math.clamp(st.scroll.y.idx + delta, range_y.min, range_y.max));
        } else {
            // the rows the lines wrap to, from the top to four below the cursor
            const to = try wrap.topToShow(arena, buf, hidden, @min(top, want_min), cursor_row, possible_rows + 1, 4, wrap_columns, params.tab_width);
            st.scroll.y.targetIdx(std.math.clamp(to, range_y.min, range_y.max));
        }
    }

    // where the cursor is in the window, from the last build's places
    if (lay.rowOf(cursor)) |i| {
        const at: usize = @intCast(@min(cursor, ranges[i].max) - ranges[i].min);
        const adv = try slice_mod.width(ui, params.font, size, tab_px, lines[i][0..at]);
        const r = area_box.rect;
        result.cursor_anchor = .{
            .x = r.min.x + gutter + size + adv - area_box.view_off.x,
            .y = r.min.y + @as(f32, @floatFromInt(i + 1)) * line_height - area_box.view_off.y,
        };
    }

    // the scroll bars
    _ = try ui.setNext(.fixed_x, 0);
    _ = try ui.setNext(.fixed_y, area.y);
    _ = try ui.setNext(.fixed_width, area.x);
    _ = try ui.setNext(.fixed_height, bar);
    st.scroll.x = try scroll_bar.scrollBar(ui, .x, .px(bar, 1), st.scroll.x, range_x, @intFromFloat(area.x));
    _ = try ui.setNext(.fixed_x, area.x);
    _ = try ui.setNext(.fixed_y, 0);
    _ = try ui.setNext(.fixed_width, bar);
    _ = try ui.setNext(.fixed_height, area.y);
    st.scroll.y = try scroll_bar.scrollBar(ui, .y, .px(bar, 1), st.scroll.y, range_y, possible_rows);

    // the wheel
    const sig = ui.signalFromBox(area_box);
    if (sig.scroll.x != 0) {
        const step: i64 = @intFromFloat(@as(f32, @floatFromInt(sig.scroll.x)) * big_glyph);
        st.scroll.x.targetIdx(std.math.clamp(st.scroll.x.idx + step, range_x.min, range_x.max));
    }
    if (sig.scroll.y != 0) st.scroll.y.targetIdx(std.math.clamp(st.scroll.y.idx + sig.scroll.y, range_y.min, range_y.max));
    st.scroll.x.clampIdx(range_x);
    st.scroll.y.clampIdx(range_y);
    if (sig.mouseOver()) {
        const m = core.wm.modifier;
        var it: ?*core.EventNode = null;
        while (ui.nextEvent(it)) |n| {
            it = n;
            const ev = &n.v;
            if (ev.kind != .scroll or ev.modifiers & m.ctrl == 0 or ev.modifiers & m.shift == 0) continue;
            ui.eatEvent(n);
            if (ev.delta_2f32.y < 0) result.font_step = 1 else if (ev.delta_2f32.y > 0) result.font_step = -1;
        }
    }
    return result;
}

/// The marks beside the numbers of the rows of `lay`, whose unusual
/// characters are `unusual`; none at all when there are none to make. A
/// wrapped line's marks for lines taken out are at its first and last row.
fn marginMarks(ui: *core.State, buf: *const Buffer, params: Params, lay: wrap.Layout, unusual: []const []const text.unusual.Mark) Allocator.Error![]const margin.Marks {
    if (unusual.len == 0 and params.saved == null and params.opened == null) return &.{};
    const colors = try margin.colors(ui);
    const out = try ui.buildArena().alloc(margin.Marks, lay.lines.len);
    for (out, lay.lines, lay.parts, 0..) |*m, line, part, i| {
        var states: [2]text.Snapshot.LineState = .{ .{}, .{} };
        for (&states, [_]?*const text.Snapshot{ params.saved, params.opened }) |*st, snap| {
            if (snap) |s| s.lineStates(buf, line, st[0..1]);
        }
        m.* = margin.of(&colors, if (unusual.len != 0) unusual[i] else &.{}, states[0], states[1]);
        if (part != 0) m.deleted_above = null;
        if (lay.continues(i)) m.deleted_below = null;
    }
    return out;
}

/// The width of the line numbers of `digits` digits, plus one, with room
/// for the folds' marks.
fn numWidth(params: Params, big_glyph: f32, digits: u64) f32 {
    const mark_glyphs: u64 = if (params.folder != null) 2 else 0;
    return if (params.line_numbers) @floor(big_glyph * @as(f32, @floatFromInt(digits + 3 + mark_glyphs))) else 0;
}

/// The primary selection's text, for its other occurrences to be marked:
/// none when it spans lines or is one character.
fn occurrence(arena: Allocator, buf: *const Buffer) Allocator.Error![]const u8 {
    const r = buf.primarySelection().range();
    if (r.len() < 2 or r.len() > 256 or buf.lineOf(r.min) != buf.lineOf(r.max)) return "";
    return buf.slice(arena, r);
}

/// The width of the cursor's line before it.
fn cursorAdvance(ui: *core.State, buf: *const Buffer, cursor: u64, font: fnt.Tag, size: f32, tab_px: f32) fnt.Error!f32 {
    const line = buf.lineRange(buf.lineOf(cursor));
    const before = try buf.slice(ui.buildArena(), .{ .min = line.min, .max = @min(cursor, line.max) });
    return slice_mod.width(ui, font, size, tab_px, before);
}

fn f(b: bool) f32 {
    return if (b) 1 else 0;
}
