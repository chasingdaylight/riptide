//! A scroll list: a region of rows of one height, of which only those in
//! view are built, with a vertical scroll bar, the wheel, and a cursor and
//! mark moved by the keyboard that the view follows. Items may take more
//! than one row each, given as blocks of rows.
//!
//! After `UI_ScrollListFlags`, `UI_ScrollListRowBlock`,
//! `UI_ScrollListParams`, `UI_ScrollListSignal`,
//! `ui_scroll_list_row_from_item`, `ui_scroll_list_item_from_row`,
//! `ui_scroll_list_begin` and `ui_scroll_list_end`
//! (`src/ui/ui_basic_widgets.h`, `ui_basic_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference's chunk list of row blocks is a slice the caller builds.

const std = @import("std");
const core = @import("../core/__root__.zig");
const scroll_bar = @import("scroll_bar.zig");
const fnt = @import("rstd").rgl.font.cache;

const Axis2 = core.Axis2;
const PointF32 = core.PointF32;
const RangeI64 = core.RangeI64;
const ScrollPt = core.ScrollPt;
const State = core.State;
const ef = core.event_flag;
const flag = core.box_flag;

/// `UI_ScrollListFlags`
pub const Flags = struct {
    /// The keyboard moves the cursor while the list has the active focus.
    nav: bool = false,
    /// The view follows the cursor when it moves.
    snap: bool = false,
};

/// `row_count` rows that show `item_count` items (`UI_ScrollListRowBlock`).
pub const RowBlock = struct {
    row_count: u64,
    item_count: u64,
};

/// A cursor or mark: a column (x) and a row (y), indexed by `Axis2`.
pub const Point = [2]i64;

/// `UI_ScrollListParams`
pub const Params = struct {
    flags: Flags = .{},
    dim_px: PointF32,
    /// Positive.
    row_height_px: f32,
    /// Empty: an item a row.
    row_blocks: []const RowBlock = &.{},
    /// Where the cursor may go, on each axis.
    cursor_range: [2]RangeI64,
    item_range: RangeI64,
    /// On each axis, the cursor's least value stands for no selection: the
    /// moves to an end stop one past it.
    cursor_min_is_empty_selection: [2]bool = .{ false, false },
};

/// The row item `item` starts at (`ui_scroll_list_row_from_item`); 0 past
/// the blocks.
pub fn rowFromItem(blocks: []const RowBlock, item: u64) u64 {
    var row: u64 = 0;
    var first_item: u64 = 0;
    for (blocks) |b| {
        if (first_item <= item and item < first_item + b.item_count) {
            return row + (item - first_item) * (b.row_count / b.item_count);
        }
        row += b.row_count;
        first_item += b.item_count;
    }
    return 0;
}

/// The first item of the block that row `row` is in
/// (`ui_scroll_list_item_from_row`); 0 past the blocks.
pub fn itemFromRow(blocks: []const RowBlock, row: u64) u64 {
    var first_row: u64 = 0;
    var item: u64 = 0;
    for (blocks) |b| {
        if (first_row <= row and row < first_row + b.row_count) return item;
        first_row += b.row_count;
        item += b.item_count;
    }
    return 0;
}

/// What `scrollListBegin` leaves for its `end`, and tells the caller.
pub const ScrollList = struct {
    scroll_pt: *ScrollPt,
    scroll_idx_range: RangeI64,
    /// The rows to build, as children of the list, one row height each.
    visible_row_range: RangeI64,
    /// The keyboard moved the cursor (`UI_ScrollListSignal`).
    cursor_moved: bool,

    /// Pops the list and scrolls it by the wheel (`ui_scroll_list_end`).
    /// Panics without its begin.
    pub fn end(self: ScrollList, ui: *State) void {
        _ = ui.pop(.pref_height);
        const list = ui.pop(.parent) orelse @panic("scroll list ended without its begin");
        _ = ui.pop(.parent);
        const sig = ui.signalFromBox(list);
        if (sig.scroll.y != 0) self.scroll_pt.targetIdx(core.clamp(self.scroll_idx_range.min, self.scroll_pt.idx + sig.scroll.y, self.scroll_idx_range.max));
        self.scroll_pt.clampIdx(self.scroll_idx_range);
    }
};

/// Moves `cursor` by one navigation event; false for an event without a
/// unit, which the reference eats all the same.
fn navigate(params: *const Params, cursor: *Point, evt: *const core.Event, rows: i64) bool {
    const d: Point = .{ evt.delta_2s32.x, evt.delta_2s32.y };
    const r = params.cursor_range;
    const empty: [2]i64 = .{ @intFromBool(params.cursor_min_is_empty_selection[0]), @intFromBool(params.cursor_min_is_empty_selection[1]) };
    const unit = evt.delta_unit orelse return false;
    switch (unit) {
        // wraps around at the ends
        .char => for (cursor, d, r) |*c, dv, ra| {
            c.* += dv;
            if (c.* < ra.min) c.* = ra.max;
            if (c.* > ra.max) c.* = ra.min;
            c.* = core.clamp(ra.min, c.*, ra.max);
        },
        .word, .line, .page => {
            if (d[0] > 0) cursor[0] = r[0].max else if (d[0] < 0) cursor[0] = r[0].min + empty[0];
            if (d[1] > 0) cursor[1] += rows - 3 else if (d[1] < 0) cursor[1] -= rows - 3;
            cursor[1] = core.clamp(r[1].min + empty[1], cursor[1], r[1].max);
        },
        .whole => for (cursor, d, r, empty) |*c, dv, ra, e| {
            if (dv > 0) c.* = ra.max else if (dv < 0) c.* = ra.min + e;
        },
    }
    return true;
}

/// Builds the list's boxes and its scroll bar, takes the keyboard's moves
/// of `cursor` and `mark` (either may be null), follows the cursor, and
/// pushes the list as parent until `end` (`ui_scroll_list_begin`).
/// `scroll_pt` must outlive `end`.
pub fn scrollListBegin(ui: *State, params: *const Params, scroll_pt: *ScrollPt, cursor_out: ?*Point, mark_out: ?*Point) fnt.Error!ScrollList {
    const rows = std.math.lossyCast(i64, params.dim_px.y / params.row_height_px);
    const items = params.item_range;
    const scroll_idx_range: RangeI64 = .{ .min = items.min, .max = @max(items.min, items.max - 1) };

    // keyboard navigation
    var moved = false;
    if (params.flags.nav and ui.isFocusActive()) if (cursor_out) |co| {
        var cursor = co.*;
        var mark = if (mark_out) |m| m.* else cursor;
        var it: ?*core.EventNode = null;
        while (ui.nextEvent(it)) |n| {
            it = n;
            const evt = &n.v;
            if ((evt.delta_2s32.x == 0 and evt.delta_2s32.y == 0) or evt.flags & ef.delete != 0) continue;
            ui.eatEvent(n);
            moved = navigate(params, &cursor, evt, rows);
            if (evt.flags & ef.keep_mark == 0) mark = cursor;
        }
        if (moved) {
            co.* = cursor;
            if (mark_out) |m| m.* = mark;
        }
    };

    // the view follows the cursor, the item before it to three after
    if (params.flags.snap and moved) if (cursor_out) |co| {
        const item = co[1] - 1;
        if (items.min <= item and item <= items.max) {
            const vis: RangeI64 = .{ .min = scroll_pt.idx - @intFromBool(scroll_pt.off < 0), .max = scroll_pt.idx + rows + 1 };
            var want: RangeI64 = .{ .min = item - 1, .max = item + 3 };
            if (params.row_blocks.len != 0) {
                want.min = @bitCast(rowFromItem(params.row_blocks, @bitCast(item)));
                want.max = want.min + 4;
            }
            const delta = @min(0, want.min - vis.min) + @max(0, want.max - vis.max);
            scroll_pt.targetIdx(core.clamp(scroll_idx_range.min, scroll_pt.idx + delta, scroll_idx_range.max));
        }
    };

    const whole_off: i64 = @intFromFloat(scroll_pt.off);
    const visible: RangeI64 = .{
        .min = core.clamp(items.min, scroll_pt.idx + whole_off - @intFromBool(scroll_pt.off < 0), items.max),
        .max = core.clamp(items.min, scroll_pt.idx + whole_off + rows + 1, items.max),
    };

    const bar_px = ui.bottom(.font_size) * 1.5;
    _ = try ui.setNext(.fixed_width, params.dim_px.x);
    _ = try ui.setNext(.fixed_height, params.dim_px.y);
    _ = try ui.setNext(.child_layout_axis, .x);
    const container = try ui.buildBoxFromKey(0, .zero);
    _ = try ui.push(.parent, container);

    var fade: core.BoxFlags = 0;
    if (scroll_pt.idx > items.min) fade |= flag.draw_fade_top;
    if (scroll_pt.idx + rows < items.max) fade |= flag.draw_fade_bottom;
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.fixed_width, params.dim_px.x - bar_px);
    _ = try ui.setNext(.fixed_height, params.dim_px.y);
    const list = try ui.buildBoxFromString(fade | flag.clip | flag.allow_overflow_y | flag.scroll, "###sp");
    // the part of a row scrolled past; as the reference, a row more when
    // the offset is negative, and one less at -1 from index 1
    const h = params.row_height_px;
    const off = scroll_pt.off;
    list.view_off.y = h * @rem(off, 1) + h * f(off < 0) - h * f(off == -1 and scroll_pt.idx == 1);
    list.view_off_target.y = list.view_off.y;

    {
        _ = try ui.push(.focus_hot, .none);
        defer _ = ui.pop(.focus_hot);
        _ = try ui.push(.focus_active, .none);
        defer _ = ui.pop(.focus_active);
        _ = try ui.setNext(.fixed_width, bar_px);
        _ = try ui.setNext(.fixed_height, params.dim_px.y);
        scroll_pt.* = try scroll_bar.scrollBar(ui, .y, .px(bar_px, 1), scroll_pt.*, scroll_idx_range, rows);
    }

    _ = try ui.push(.parent, list);
    _ = try ui.push(.pref_height, .px(h, 1));
    return .{ .scroll_pt = scroll_pt, .scroll_idx_range = scroll_idx_range, .visible_row_range = visible, .cursor_moved = moved };
}

fn f(b: bool) f32 {
    return if (b) 1 else 0;
}
