//! The lines in view of an editor: floating line numbers on a blurred
//! background, the lines' text in its colors, the selections with corners
//! rounded where they meet the lines above and below, the cursors with the
//! primary one's trail, the matches of a search and the selection's other
//! occurrences, unusual characters tinted under the text, the marks beside the lines'
//! numbers (`margin.zig`), a wrapped line's number on its first row only,
//! and the mouse (`mouse.zig`), a drag that began with Alt selecting a
//! column.
//!
//! After `rd_code_slice` (`src/raddbg/raddbg_widgets.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools; without
//! its margins, debugger annotations and hover evaluation. The reference
//! draws its extras when it builds a line; they are drawn here when the
//! line is, from this frame's rectangles.

const std = @import("std");
const rstd = @import("rstd");
const annotations = @import("annotations.zig");
const core = @import("../core/__root__.zig");
const debug_margins = @import("debug_margins.zig");
const fold_mark = @import("fold_mark.zig");
const margin = @import("margin.zig");
const mouse = @import("mouse.zig");
const notes_mod = @import("notes.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Box = core.Box;
const Bucket = rstd.rgl.drawlist.Bucket;
const Buffer = text.Buffer;
const FStrList = rstd.rgl.drawlist.FStrList;
const Range = text.Range;
const Selection = text.Selection;
const Unusual = text.unusual.Mark;
const State = core.State;
const flag = core.box_flag;
const fnt = rstd.rgl.font.cache;
const sf = core.signal_flag;
const text = rstd.text;

pub const Params = struct {
    font: fnt.Tag,
    font_size: f32,
    /// In pixels.
    tab_size: f32,
    line_height: f32,
    /// Zero without line numbers.
    line_num_width: f32,
    /// How far the line numbers float right of the slice's start: the
    /// horizontal scroll, so that they stay in view.
    margin_float_off: f32,
    text_max_width: f32,
    /// The line each row shows; with folds closed, not one after another.
    rows: []const u64,
    /// Which of its line's rows each row is, where lines wrap; none at all
    /// where they do not.
    parts: []const u32 = &.{},
    /// Each row's fold mark; none at all without folds.
    marks: []const Mark = &.{},
    /// Each row's most severe note; none at all without notes.
    severities: []const ?notes_mod.Severity = &.{},
    /// Each row's underlines; none at all without notes.
    underlines: []const []const notes_mod.Underline = &.{},
    /// Each row's characters outside plain ASCII; none at all when they
    /// are not marked.
    unusual: []const []const Unusual = &.{},
    /// Each row's marks beside its number; none at all without any.
    margin: []const margin.Marks = &.{},
    /// The width of the line numbers, in digits, for the marks to line up.
    digits: u64 = 1,
    /// The number each line shows in place of its own, 0 for none; its own
    /// where empty.
    line_labels: []const u32 = &.{},
    /// Each row's text, without its line ending, and its bytes.
    lines: []const []const u8,
    ranges: []const Range,
    fstrs: []const FStrList,
    search: []const u8 = "",
    /// The primary selection's text, whose other occurrences are marked.
    occurrence: []const u8 = "",
    /// Where a drag with Alt began, for a column selection; kept from frame
    /// to frame by the caller.
    column_from: *?text.Point,
    /// Columns between tab stops, and the width of a column in pixels.
    tab_width: u64 = 4,
    column_width: f32 = 0,
    /// The marks of the debugger's margins before the line numbers; no
    /// margins for null.
    debug: ?[]const debug_margins.Mark = null,
    /// Each of those margins' width.
    margin_width: f32 = 0,
    /// The notes of the column before the numbers, by line, and its width;
    /// no column for a width of 0.
    annotations: []const annotations.Annotation = &.{},
    annotation_width: f32 = 0,

    /// The width of the debugger's margins together; 0 without them.
    fn marginsWidth(self: *const Params) f32 {
        return if (self.debug != null) self.margin_width * 2 else 0;
    }

    fn partOf(self: *const Params, i: usize) u32 {
        return if (self.parts.len != 0) self.parts[i] else 0;
    }

    /// Whether row `i`'s line goes on in the next row.
    fn continues(self: *const Params, i: usize) bool {
        return i + 1 < self.parts.len and self.parts[i + 1] != 0;
    }
};

/// A row's fold: none, one open, or one closed.
pub const Mark = fold_mark.Mark;

pub const Signal = struct {
    base: core.Signal,
    /// The offset under the mouse.
    mouse_off: u64,
    /// The mouse's row: where its text begins, in the window, and its
    /// first offset and text.
    row_x: f32 = 0,
    row_min: u64 = 0,
    row_text: []const u8 = "",
    /// The line whose fold mark was clicked.
    fold: ?u64 = null,
    /// A click in the debugger's margins.
    debug_click: ?debug_margins.Click = null,
};

/// The width of `s`; 0 without a font cache.
pub fn width(ui: *const State, font: fnt.Tag, size: f32, tab_size: f32, s: []const u8) fnt.Error!f32 {
    const c = ui.font_cache orelse return 0;
    return (try c.dimFromString(font, size, 0, tab_size, s)).x;
}

/// Builds the rows of `p` keyed by `string`, and takes the mouse's clicks
/// and drags into `buf`'s selections.
pub fn slice(ui: *State, buf: *Buffer, p: *const Params, string: []const u8) fnt.Error!Signal {
    const arena = ui.buildArena();
    const focused = ui.isFocusActive();
    const count = p.lines.len;
    const all_height = p.line_height * @as(f32, @floatFromInt(count));
    const padding = p.font_size;

    _ = try ui.setNext(.child_layout_axis, .x);
    _ = try ui.setNext(.pref_width, .px(p.text_max_width, 1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    const top = try ui.buildBoxFromString(flag.disable_focus_effects | flag.draw_border, string);
    _ = try ui.push(.parent, top);
    defer _ = ui.pop(.parent);
    _ = try ui.push(.focus_hot, .off);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.push(.focus_active, .off);
    defer _ = ui.pop(.focus_active);

    // the debugger's margins, the notes, the line numbers, then their background
    const margins_w = p.marginsWidth();
    const gutter = margins_w + p.annotation_width + p.line_num_width;
    var debug_click: ?debug_margins.Click = null;
    if (p.debug) |marks| debug_click = try debug_margins.build(ui, top, .{
        .marks = marks,
        .rows = p.rows,
        .parts = p.parts,
        .line_height = p.line_height,
        .margin_width = p.margin_width,
        .float_off = p.margin_float_off,
        .font = p.font,
        .font_size = p.font_size,
    });
    if (p.annotation_width > 0) try annotations.build(ui, .{
        .notes = p.annotations,
        .rows = p.rows,
        .parts = p.parts,
        .line_height = p.line_height,
        .width = p.annotation_width,
        .float_off = p.margin_float_off + margins_w,
        .font = p.font,
        .font_size = p.font_size,
    });
    var fold: ?u64 = null;
    if (p.line_num_width > 0) {
        _ = try ui.pushTag("floating");
        defer _ = ui.popTag();
        _ = try ui.setNext(.fixed_x, @floor(p.margin_float_off + margins_w + p.annotation_width));
        _ = try ui.setNext(.pref_width, .px(p.line_num_width, 1));
        _ = try ui.setNext(.pref_height, .px(all_height, 1));
        _ = try ui.setNext(.flags, flag.draw_side_right);
        _ = try ui.columnBegin();
        _ = try ui.push(.pref_height, .px(p.line_height, 1));
        _ = try ui.push(.font, p.font);
        _ = try ui.push(.font_size, p.font_size);
        try ui.pushCornerRadius(0);
        for (p.ranges, p.rows, 0..) |r, row, i| {
            const selected = touches(buf.selections.items, r);
            const severity = if (p.severities.len != 0) p.severities[i] else null;
            if (severity) |sev| {
                _ = try ui.setNextTag(sev.tag());
            } else if (!selected) _ = try ui.setNextTag("weak");
            // a wrapped line's number on its first row only
            const label: ?u64 = if (p.line_labels.len == 0) null else if (row < p.line_labels.len) p.line_labels[@intCast(row)] else 0;
            const box = if (p.partOf(i) != 0 or label == 0) try ui.buildBoxFromKey(0, .zero) else if (label) |n| try ui.buildBoxFromPrint(flag.draw_text, "{d}##line_label_{d}", .{ n, row }) else if (p.marks.len == 0) try ui.buildBoxFromPrint(flag.draw_text, "{d}##line_num", .{row + 1}) else box: {
                // a mark takes its row's clicks before the text does
                const mark = p.marks[i];
                const clickable = if (mark == .none) 0 else flag.mouse_clickable;
                const b = try ui.buildBoxFromPrint(flag.draw_text | clickable, "##fold_{d}", .{row + 1});
                try fold_mark.equip(ui, b, p.font, p.font_size, p.digits, row + 1, mark);
                if (mark != .none and ui.signalFromBox(b).pressed()) fold = row;
                break :box b;
            };
            if (p.margin.len != 0 and p.margin[i].any()) ui.equipCustomDraw(box, margin.draw, @constCast(&p.margin[i]));
        }
        ui.popCornerRadius();
        _ = ui.pop(.font_size);
        _ = ui.pop(.font);
        _ = ui.pop(.pref_height);
        _ = ui.columnEnd();
    }
    if (gutter > 0) {
        _ = try ui.setNext(.pref_width, .px(gutter, 1));
        _ = try ui.setNext(.pref_height, .px(all_height, 1));
        _ = try ui.setNext(.fixed_x, @floor(p.margin_float_off));
        _ = try ui.buildBoxFromKey(flag.draw_background_blur | flag.draw_background | flag.draw_drop_shadow, .zero);
    }

    // the box the mouse acts on, over the numbers and the lines
    _ = try ui.setNext(.hover_cursor, .i_bar);
    _ = try ui.setNext(.pref_width, .px(p.text_max_width, 1));
    _ = try ui.setNext(.pref_height, .px(all_height, 1));
    const container = try ui.buildBoxFromString(flag.mouse_clickable, "text_container");

    // the mouse's row and offset
    const rows_f: f32 = @floatFromInt(count);
    const row_f = std.math.clamp(@floor((ui.mouse.y - container.rect.min.y) / p.line_height), 0, @max(rows_f - 1, 0));
    const mouse_row: usize = @intFromFloat(row_f);
    var mouse_off: u64 = 0;
    var mouse_line: Range = .{ .min = 0, .max = 0 };
    // the mouse's line and column, past the line's end too
    var here: text.Point = .{};
    const row_x = container.rect.min.x + gutter + padding;
    if (count > 0) {
        mouse_line = p.ranges[mouse_row];
        const x = ui.mouse.x - container.rect.min.x - gutter - padding;
        const col = if (ui.font_cache) |c| try c.charPosFromX(p.font, p.font_size, 0, p.tab_size, p.lines[mouse_row], x) else 0;
        mouse_off = std.math.clamp(mouse_line.min + col, p.ranges[0].min, p.ranges[count - 1].max);
        // a letter and its marks are places of their own to the font
        mouse_off = text.clusters.floor(buf, mouse_off);
        // a wrapped row's end shows on the next row
        if (p.continues(mouse_row) and mouse_off >= mouse_line.max) mouse_off = text.clusters.prev(buf, mouse_line.max);
        const row = p.rows[mouse_row];
        const lead = if (p.partOf(mouse_row) != 0) text.columns.between(buf, buf.lineStart(row), mouse_line.min, p.tab_width) else 0;
        const cols: u64 = if (p.column_width > 0) @intFromFloat(@max(0, @round(x / p.column_width))) else 0;
        here = .{ .row = row, .column = lead + cols };
    }

    // clicks and drags; a drag that began with Alt selects a column
    const sig = ui.signalFromBox(container);
    if (sig.pressed()) p.column_from.* = if (sig.event_flags & core.wm.modifier.alt != 0) here else null;
    const column_from: ?text.Point = if (p.column_from.*) |from| (if (!sig.pressed() and !std.meta.eql(from, here)) from else null) else null;
    if (sig.dragging() and count > 0) {
        if (column_from) |from| {
            const c = try text.cursors.column(arena, buf, from, here, p.tab_width);
            buf.closeStep();
            try buf.setSelections(c.selections, c.primary);
        } else {
            var drag: Range = .{ .min = mouse_off, .max = mouse_off };
            if (sig.f & sf.left_triple_dragging != 0) {
                drag = buf.lineRange(p.rows[mouse_row]);
            } else if (sig.f & sf.left_double_dragging != 0) {
                const word = mouse.wordAt(p.lines[mouse_row], mouse_line, mouse_off);
                drag = .{ .min = text.clusters.floor(buf, word.min), .max = text.clusters.ceil(buf, word.max) };
            }
            try mouse.select(arena, buf, sig, drag, mouse_off);
        }
    }

    // the lines
    {
        _ = try ui.push(.parent, container);
        defer _ = ui.pop(.parent);
        if (gutter > 0) {
            _ = try ui.setNext(.pref_width, .px(gutter, 1));
            _ = try ui.setNext(.pref_height, .px(all_height, 1));
            _ = try ui.buildBoxFromKey(0, .zero);
        }
        _ = try ui.setNext(.pref_width, .pct(1, 0));
        _ = try ui.setNext(.pref_height, .px(all_height, 1));
        _ = try ui.columnBegin();
        defer _ = ui.columnEnd();
        _ = try ui.push(.pref_height, .px(p.line_height, 1));
        defer _ = ui.pop(.pref_height);
        _ = try ui.push(.font, p.font);
        defer _ = ui.pop(.font);
        _ = try ui.push(.font_size, p.font_size);
        defer _ = ui.pop(.font_size);
        try ui.pushCornerRadius(0);
        defer ui.popCornerRadius();

        const colors: Colors = .{
            .selection = try ui.colorFromName("selection"),
            .cursor = try ui.colorFromName("cursor"),
            .pop = pop: {
                _ = try ui.pushTag("pop");
                defer _ = ui.popTag();
                break :pop try ui.colorFromName("background");
            },
            .match = match: {
                _ = try ui.pushTag("match");
                defer _ = ui.popTag();
                break :match try ui.colorFromName("background");
            },
            .notes = if (p.severities.len != 0) try notes_mod.colors(ui) else @splat(.blank),
            .unusual = if (p.unusual.len != 0) (try margin.colors(ui)).unusual else @splat(.blank),
        };
        const selections = try arena.dupe(Selection, buf.selections.items);
        const dragging = ui.activeKey(.left).eql(container.key);
        for (p.lines, p.ranges, p.fstrs, 0..) |line, r, fs, i| {
            _ = try ui.setNext(.text_padding, padding);
            _ = try ui.setNext(.tab_size, p.tab_size);
            const part = p.partOf(i);
            const key = if (part == 0) try core.Key.fromPrint(arena, top.key, "ln_{x}", .{p.rows[i]}) else try core.Key.fromPrint(arena, top.key, "ln_{x}_{d}", .{ p.rows[i], part });
            const box = try ui.buildBoxFromKey(flag.disable_text_trunc | flag.draw_text | flag.disable_id_string, key);
            try ui.equipDisplayFstrs(box, &fs);
            const d = try arena.create(LineDraw);
            d.* = .{
                .ui = ui,
                .line = line,
                .range = r,
                .prev = if (i > 0) p.ranges[i - 1] else null,
                .next = if (i + 1 < count) p.ranges[i + 1] else null,
                .row = i,
                .continues = p.continues(i),
                .selections = selections,
                .primary = buf.primary,
                .container = container,
                .colors = colors,
                .focused = focused,
                .trail = !dragging,
                .tint = if (p.severities.len != 0) if (p.severities[i]) |sev| colors.notes[@backingInt(sev)] else null else null,
                .underlines = if (p.underlines.len != 0) p.underlines[i] else &.{},
                .unusual = if (p.unusual.len != 0) p.unusual[i] else &.{},
                .search = if (sig.dragging() or sig.released()) "" else p.search,
                .occurrence = if (sig.dragging() or sig.released()) "" else p.occurrence,
                .font_size = p.font_size,
                .tab_size = p.tab_size,
                .line_height = p.line_height,
            };
            ui.equipCustomDraw(box, drawLine, d);
            if (d.unusual.len != 0) ui.equipCustomUnderdraw(box, drawUnder, d);
        }
    }
    const row_text = if (count > 0) p.lines[mouse_row] else "";
    return .{ .base = sig, .mouse_off = mouse_off, .row_x = row_x, .row_min = mouse_line.min, .row_text = row_text, .fold = fold, .debug_click = debug_click };
}

/// Whether a selection or cursor is on the line `r`.
fn touches(selections: []const Selection, r: Range) bool {
    for (selections) |s| {
        const sr = s.range();
        if (sr.min < r.max and r.min < sr.max) return true;
        if (r.min <= s.cursor and s.cursor <= r.max) return true;
    }
    return false;
}

const Colors = struct { selection: core.RGBAf32, cursor: core.RGBAf32, pop: core.RGBAf32, match: core.RGBAf32, notes: [3]core.RGBAf32, unusual: [3]core.RGBAf32 };

/// What a line's custom drawing needs.
const LineDraw = struct {
    ui: *State,
    line: []const u8,
    range: Range,
    prev: ?Range,
    next: ?Range,
    row: usize,
    /// The line goes on in the next row, where the row's end shows.
    continues: bool,
    selections: []const Selection,
    primary: usize,
    container: *Box,
    colors: Colors,
    focused: bool,
    trail: bool,
    /// The color of the line's most severe note.
    tint: ?core.RGBAf32,
    underlines: []const notes_mod.Underline,
    unusual: []const Unusual,
    search: []const u8,
    occurrence: []const u8,
    font_size: f32,
    tab_size: f32,
    line_height: f32,

    fn px(self: *const LineDraw, box: *const Box, off: u64) fnt.Error!f32 {
        return (try self.place(box, off)).x;
    }

    /// Where the offset `off` is on the line.
    fn place(self: *const LineDraw, box: *const Box, off: u64) fnt.Error!fnt.Place {
        const c = self.ui.font_cache orelse return .{ .x = 0 };
        const n: usize = @intCast(@min(off -| self.range.min, self.line.len));
        return c.placeOf(box.font orelse return .{ .x = 0 }, box.font_size, 0, self.tab_size, self.line, n);
    }
};

fn intersect(a: Range, b: Range) Range {
    return .{ .min = @max(a.min, b.min), .max = @min(a.max, b.max) };
}

/// Under one line's text: its unusual characters tinted, an emoji of
/// several code points once; one that takes no room, a bar.
fn drawUnder(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d: *const LineDraw = @ptrCast(@alignCast(user_data orelse return));
    const x0 = box.rect.min.x + d.font_size;
    for (d.unusual) |m| {
        const end = try d.place(box, d.range.min + m.max);
        if (end.inside) continue;
        const a = try d.px(box, d.range.min + m.min);
        const b = @max(end.x, a + @max(2, @floor(d.font_size * 0.25)));
        var color = d.colors.unusual[@backingInt(m.kind)];
        color.a *= 0.35;
        _ = try bucket.rect(arena, .{ .min = .{ .x = x0 + a, .y = box.rect.min.y + 1 }, .max = .{ .x = x0 + b, .y = box.rect.max.y - 1 } }, color, 2, 0, 1);
    }
}

/// The search's matches, the selections and the cursors on one line.
fn drawLine(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d: *const LineDraw = @ptrCast(@alignCast(user_data orelse return));
    const ui = d.ui;
    const pad = d.font_size;
    const x0 = box.rect.min.x + pad;

    // the tint of the line's notes
    if (d.tint) |t| {
        var color = t;
        color.a *= 0.12;
        _ = try bucket.rect(arena, box.rect, color, 0, 0, 1);
    }

    // the notes' underlines
    for (d.underlines) |u| {
        const a = try d.px(box, d.range.min + u.min);
        const b = try d.px(box, d.range.min + u.max);
        const t = @max(1, @floor(d.font_size * 0.1));
        const y = box.rect.max.y - d.line_height * 0.2;
        _ = try bucket.rect(arena, .{ .min = .{ .x = x0 + a, .y = y }, .max = .{ .x = x0 + @max(b, a + 2), .y = y + t } }, d.colors.notes[@backingInt(u.severity)], 0, 0, 0);
    }

    // the primary selection's other occurrences
    if (d.occurrence.len != 0) {
        const sel = d.selections[d.primary].range();
        var color = d.colors.match;
        color.a *= 0.5;
        var at: usize = 0;
        while (std.mem.findPos(u8, d.line, at, d.occurrence)) |pos| : (at = pos + 1) {
            if (d.range.min + pos == sel.min) continue;
            const a = try d.px(box, d.range.min + pos);
            const b = try d.px(box, d.range.min + pos + d.occurrence.len);
            _ = try bucket.rect(arena, .{ .min = .{ .x = x0 + a, .y = box.rect.min.y }, .max = .{ .x = x0 + b + 2, .y = box.rect.max.y } }, color, 4, 0, 1);
        }
    }

    // matches of the search
    if (d.search.len != 0) {
        var color = d.colors.pop;
        if (!d.focused) color.a *= 0.5;
        color.a *= 0.2;
        var at: usize = 0;
        while (std.ascii.findIgnoreCasePos(d.line, at, d.search)) |pos| : (at = pos + 1) {
            const a = try d.px(box, d.range.min + pos);
            const b = try d.px(box, d.range.min + pos + d.search.len);
            _ = try bucket.rect(arena, .{ .min = .{ .x = x0 + a, .y = box.rect.min.y }, .max = .{ .x = x0 + b + 2, .y = box.rect.max.y } }, color, 4, 0, 1);
        }
    }

    // selections, their corners rounded where the lines above and below do not go on
    var sel_color = d.colors.selection;
    if (!d.focused) sel_color.a *= 0.5;
    const radius = d.font_size * 0.4;
    for (d.selections) |s| {
        const sr = s.range();
        const in = intersect(sr, d.range);
        if (in.min >= in.max) continue;
        const a = try d.px(box, in.min);
        const b = try d.px(box, in.max);
        const rect: Bounds = .{
            .min = .{ .x = x0 + a - 2, .y = @floor(box.rect.min.y) - 1 },
            .max = .{ .x = x0 + b + 2, .y = @ceil(box.rect.max.y) + 1 },
        };
        const inst = try bucket.rect(arena, rect, sel_color, radius, 0, 1);
        const cur: Range = .{ .min = in.min - d.range.min, .max = in.max - d.range.min };
        const prev = neighbor(d.prev, sr);
        const next = neighbor(d.next, sr);
        // indexed by `Corner`: top left, bottom left, top right, bottom right
        const round: [4]bool = .{
            if (prev) |pv| pv.min > cur.min else true,
            if (next) |nx| nx.min > cur.min or nx.max < cur.min else true,
            if (prev) |pv| cur.max > pv.max or cur.max < pv.min else true,
            if (next) |nx| cur.max > nx.max else true,
        };
        for (&inst.corner_radii, round) |*c, r| c.* = if (r) radius else 0;
    }

    // the cursors; the primary one's trail
    const thickness = @max(1, @floor(box.font_size / 10));
    const tp = box.textPosition(ui.font_cache);
    var cursor_color = d.colors.cursor;
    if (!d.focused) cursor_color.a *= 0.5;
    for (d.selections, 0..) |s, i| {
        if (s.cursor < d.range.min or s.cursor > d.range.max or (d.continues and s.cursor == d.range.max)) continue;
        const off_px = try d.px(box, s.cursor);
        const y0 = box.rect.min.y - d.font_size * 0.125;
        const y1 = box.rect.max.y + d.font_size * 0.125;
        _ = try bucket.rect(arena, .{ .min = .{ .x = tp.x + off_px, .y = y0 }, .max = .{ .x = tp.x + off_px + thickness, .y = y1 } }, cursor_color, 1, 0, 0);
        if (i != d.primary) continue;
        const cy = d.container.rect.min.y + @as(f32, @floatFromInt(d.row)) * d.line_height - d.font_size * 0.125;
        const cy_anim = try ui.animate(.fromString(d.container.key, "cursor_y_px"), cy, .{ .initial = cy });
        const cx_anim = try ui.animate(.fromString(d.container.key, "cursor_off_px"), off_px, .{ .initial = off_px });
        if (!d.trail) continue;
        var trail_color = d.colors.cursor;
        trail_color.a *= 0.25;
        const lo = @min(cx_anim, off_px);
        const hi = @max(cx_anim, off_px);
        const inst = try bucket.rect(arena, .{ .min = .{ .x = tp.x + lo, .y = y0 }, .max = .{ .x = tp.x + hi, .y = y1 } }, trail_color, ui.top(.font_size) * 0.2, 0, 1);
        const Corner = rstd.rgl.rect.Corner;
        inst.shear = cy - cy_anim;
        if (off_px > cx_anim) {
            inst.dst = inst.dst.shift(.{ .x = 0, .y = -inst.shear });
            inst.colors[@backingInt(Corner.top_left)].a *= 0.1;
            inst.colors[@backingInt(Corner.bottom_left)].a *= 0.1;
        } else {
            inst.shear *= -1;
            inst.colors[@backingInt(Corner.top_right)].a *= 0.1;
            inst.colors[@backingInt(Corner.bottom_right)].a *= 0.1;
        }
    }
}

/// The part of `sel` on a neighboring line, as offsets in that line.
fn neighbor(line: ?Range, sel: Range) ?Range {
    const l = line orelse return null;
    const in = intersect(l, sel);
    if (in.min >= in.max) return null;
    return .{ .min = in.min - l.min, .max = in.max - l.min };
}
