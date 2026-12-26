//! A row of the Memory view: its address, its cells with the marks over
//! them, and its ASCII text. Ported from "build rows" of
//! `RD_VIEW_UI_FUNCTION_DEF(memory)` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const annotations = @import("annotations.zig");
const bars = @import("bars.zig");
const rows = @import("rows.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;

/// What a row is built from.
pub const RowIn = struct {
    memory: []const u8,
    bad: []const u64,
    changed: []const u64,
    viz: Range,
    marks: *const annotations.Marks,
    sel_last: Range,
    view_min: u64,
    cols: u64,
    row: u64,
    hover: ?u64,
    /// The bytes another view's hover lights.
    lit: Range,
    edit_digit: ?u8,
    cursor: u64,
    weak_cells: bool,
};

/// A row: its address, its cells and its ASCII text.
pub fn build(s: *core.State, a: Allocator, d: bars.Dims, range: Range, in: RowIn) core.Error!void {
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .px(d.row_h, 1));
    _ = try s.setNext(.child_layout_axis, .x);
    const row = try s.buildBoxFromPrint(0, "###row_{x}", .{range.min});
    _ = try s.push(.parent, row);
    defer _ = s.pop(.parent);
    _ = try s.push(.font, d.font);
    defer _ = s.pop(.font);
    _ = try s.push(.font_size, d.cell_fs);
    defer _ = s.pop(.font_size);

    const in_sel = in.sel_last.max >= range.min and in.sel_last.min < range.max;
    if (!in_sel) _ = try s.setNextTag("weak");
    _ = try s.setNext(.pref_width, .px(d.addr_w, 1));
    _ = try widgets.label(s, try rows.addressText(a, range.min, d.addr_digits));

    _ = try s.pushTag("weak");
    const zero_color = try s.colorFromName("text");
    _ = s.popTag();
    _ = try s.pushTag("neutral");
    const full_color = try s.colorFromName("text");
    _ = s.popTag();
    const text_color = try s.colorFromName("text");
    var v = range.min;
    while (v < range.min + in.cols) : (v += 1) {
        _ = try s.setNext(.pref_width, .px(d.cell_w, 1));
        if (v >= range.max) {
            _ = try s.buildBoxFromKey(0, .zero);
            continue;
        }
        const i: usize = @intCast(v - in.viz.min);
        const byte = in.memory[i];
        const is_bad = rows.bit(in.bad, i);
        const is_changed = rows.bit(in.changed, i);
        const is_lit = in.lit.min <= v and v < in.lit.max;
        const selected = in.sel_last.min <= v and v <= in.sel_last.max;
        var cell_flags = flag.draw_text | rows.outline(in.sel_last, in.view_min, in.cols, in.row, v);
        if (in.hover == v) cell_flags |= flag.draw_border;
        if (is_changed or is_bad or is_lit) {
            _ = try s.setNextTag(if (is_bad) "bad_pop" else if (is_changed) "fresh" else "pop");
            cell_flags |= flag.draw_background;
        } else if (in.marks.last(v)) |an| if (try rows.background(s, an)) |bg| {
            cell_flags |= flag.draw_background;
            _ = try s.setNext(.background_color, bg);
        };
        if (in.weak_cells) _ = try s.setNextTag("weak");
        _ = try s.setNext(.text_alignment, .center);
        const cell = try s.buildBoxFromKey(cell_flags, .zero);
        _ = try s.push(.parent, cell);
        defer _ = s.pop(.parent);
        var color = rows.byteColor(zero_color, full_color, byte);
        if (selected or is_changed) color = if (selected) text_color else full_color;
        var text = rows.cellText(byte, is_bad);
        if (v == in.cursor) if (in.edit_digit) |dg| {
            text = try a.dupe(u8, &.{dg});
            _ = try s.pushTag("bad");
            color = try s.colorFromName("text");
            _ = s.popTag();
        };
        var list: rstd.rgl.drawlist.FStrList = .empty;
        try list.push(a, .{ .string = text, .params = .{ .font = d.font, .raster_flags = s.top(.text_raster_flags), .color = color, .size = d.cell_fs } });
        try s.equipDisplayFstrs(cell, &list);
        try opener(s, d, in.marks, v);
    }
    _ = try s.spacer(.px(d.glyph_w * 1.5, 1));

    // the ASCII text, the selection's part on its color
    const lo: usize = @intCast(range.min - in.viz.min);
    const ascii = try rows.asciiText(a, in.memory[lo..][0..@intCast(range.len())]);
    const sel_lo: usize = @intCast(std.math.clamp(in.sel_last.min, range.min, range.max) - range.min);
    const sel_hi: usize = @intCast(std.math.clamp(in.sel_last.max +| 1, range.min, range.max) - range.min);
    const parts = [_][]const u8{ ascii[0..sel_lo], ascii[sel_lo..sel_hi], ascii[sel_hi..] };
    for (parts, 0..) |part, k| {
        if (part.len == 0) continue;
        if (k == 1) _ = try s.setNextTag("selection");
        _ = try s.setNext(.pref_width, .px(d.glyph_w * @as(f32, @floatFromInt(part.len)), 1));
        _ = try s.setNext(.text_padding, 0);
        _ = try s.buildBoxFromPrint(flag.draw_text | flag.disable_text_trunc | (if (k == 1) flag.draw_background else 0), "{s}", .{part});
    }
}

/// The mark at the first byte of an annotation beginning at `v`, in its cell.
fn opener(s: *core.State, d: bars.Dims, marks: *const annotations.Marks, v: u64) core.Error!void {
    for (marks.at(v)) |id| {
        const an = &marks.list.items[id];
        if (an.range.min != v) continue;
        const color = try rows.background(s, an) orelse continue;
        const size = d.cell_w / 4;
        _ = try s.setNext(.border_color, color);
        _ = try s.setNext(.fixed_x, -size * 0.125);
        _ = try s.setNext(.fixed_y, -size * 0.125);
        _ = try s.setNext(.fixed_width, size);
        _ = try s.setNext(.fixed_height, size);
        _ = try s.buildBoxFromKey(flag.floating | flag.draw_side_left | flag.draw_side_top, .zero);
        return;
    }
}
