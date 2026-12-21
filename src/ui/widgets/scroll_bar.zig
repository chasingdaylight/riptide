//! A scroll bar: arrow buttons at its ends and a scroller between them,
//! sized by the part of the range in view, over a range of indices.
//!
//! After `ui_scroll_bar` (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const basic = @import("basic.zig");
const core = @import("../core/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const Axis2 = core.Axis2;
const RangeI64 = core.RangeI64;
const ScrollPt = core.ScrollPt;
const Signal = core.Signal;
const Size = core.Size;
const State = core.State;
const flag = core.box_flag;

/// What a drag of the scroller starts from (`UI_ScrollBarDragData`).
const DragData = struct {
    start_pt: ScrollPt,
    scroll_space_px: f32,
};

/// `v` within `r`, `r.min` first when they cross (`clamp_1s64`).
pub fn clampToRange(r: RangeI64, v: i64) i64 {
    return if (v < r.min) r.min else if (v > r.max) r.max else v;
}

fn dragging(sig: ?Signal) bool {
    return if (sig) |s| s.dragging() else false;
}

/// The arrow button at one end.
fn arrowButton(ui: *State, axis: Axis2, off_axis_size: Size, disabled: core.BoxFlags, icon: core.IconKind, comptime name: []const u8) fnt.Error!Signal {
    _ = try ui.pushPrefSize(axis, off_axis_size);
    defer _ = ui.popPrefSize(axis);
    _ = try ui.push(.flags, flag.draw_border | disabled);
    defer _ = ui.pop(.flags);
    _ = try ui.push(.text_alignment, .center);
    defer _ = ui.pop(.text_alignment);
    _ = try ui.push(.font, ui.iconFont());
    defer _ = ui.pop(.font);
    _ = try ui.push(.text_raster_flags, .{ .smooth = true });
    defer _ = ui.pop(.text_raster_flags);
    _ = try ui.pushTag("weak");
    defer _ = ui.popTag();
    return basic.button(ui, try ui.buildArena().print("{s}##" ++ name ++ "{d}", .{ ui.iconString(icon), axis.index() }));
}

/// A part of the scroll area before or after the scroller, `pct` of it.
fn space(ui: *State, axis: Axis2, pct: f32, string: []const u8) fnt.Error!Signal {
    _ = try ui.setNextPrefSize(axis, .pct(pct, 0));
    return ui.signalFromBox(try ui.buildBoxFromString(flag.clickable, string));
}

/// A scroll bar along `axis`, `off_axis_size` thick, for `pt` in
/// `idx_range` with `view_num_indices` in view; the point moved by a drag
/// of the scroller, or by one each frame an arrow or the space beside the
/// scroller is held (`ui_scroll_bar`). Disabled when the range is one
/// index.
pub fn scrollBar(ui: *State, axis: Axis2, off_axis_size: Size, pt: ScrollPt, idx_range: RangeI64, view_num_indices: i64) fnt.Error!ScrollPt {
    _ = try ui.pushTag("scroll_bar");
    defer _ = ui.popTag();
    _ = try ui.push(.font_size, ui.bottom(.font_size) * 0.65);
    defer _ = ui.pop(.font_size);

    const range_dim = @max(idx_range.max - idx_range.min, 1);
    const range_dim_f: f64 = @floatFromInt(range_dim);
    const scrollable = idx_range.min != idx_range.max;
    const disabled: core.BoxFlags = if (scrollable) 0 else flag.disabled;

    _ = try ui.setNextPrefSize(axis.flip(), off_axis_size);
    _ = try ui.setNext(.child_layout_axis, axis);
    const container = try ui.buildBoxFromKey(flag.draw_border, .zero);
    _ = try ui.push(.parent, container);
    defer _ = ui.pop(.parent);

    const min_icon: core.IconKind = if (axis == .x) .left_arrow else .up_arrow;
    const min_sig = try arrowButton(ui, axis, off_axis_size, disabled, min_icon, "_min_scroll_");

    var before: ?Signal = null;
    var after: ?Signal = null;
    var scroller: Signal = undefined;
    _ = try ui.setNextPrefSize(axis, .pct(1, 0));
    _ = try ui.setNext(.child_layout_axis, axis);
    const area = try ui.buildBoxFromPrint(0, "##_scroll_area_{d}", .{axis.index()});
    {
        _ = try ui.push(.parent, area);
        defer _ = ui.pop(.parent);
        const off_pct: f32 = @floatCast(@as(f64, @floatFromInt(pt.idx - idx_range.min)) / range_dim_f);
        if (scrollable) before = try space(ui, axis, off_pct, "##scroll_area_before");
        {
            _ = try ui.push(.flags, disabled);
            defer _ = ui.pop(.flags);
            const in_view: f32 = @floatCast(@as(f64, @floatFromInt(@max(view_num_indices, 1))) / range_dim_f);
            _ = try ui.pushPrefSize(axis, .pct(core.clamp(0.05, in_view, 1), 0));
            defer _ = ui.popPrefSize(axis);
            scroller = try basic.button(ui, try ui.buildArena().print("##_scroller_{d}", .{axis.index()}));
        }
        if (scrollable) after = try space(ui, axis, 1 - off_pct, "##scroll_area_after");
    }

    const max_icon: core.IconKind = if (axis == .x) .right_arrow else .down_arrow;
    const max_sig = try arrowButton(ui, axis, off_axis_size, disabled, max_icon, "_max_scroll_");

    var new_pt = pt;
    if (scroller.dragging()) {
        if (scroller.pressed()) {
            const area_px = @floor(core.axisComponent(area.rect.size(), axis));
            const scroller_px = @floor(core.axisComponent(scroller.box.rect.size(), axis));
            const d: DragData = .{ .start_pt = pt, .scroll_space_px = area_px - scroller_px };
            try ui.storeDragData(std.mem.asBytes(&d));
        }
        const bytes = try ui.dragData(@sizeOf(DragData));
        const d = std.mem.bytesToValue(DragData, bytes[0..@sizeOf(DragData)]);
        const drag_pct = core.axisComponent(ui.dragDelta(), axis) / d.scroll_space_px;
        // a float in the reference, truncated; NaN, from no space, moves nothing
        const moved = @as(f32, @floatFromInt(d.start_pt.idx)) + drag_pct * @as(f32, @floatFromInt(range_dim));
        const new_idx = if (std.math.isNan(moved)) d.start_pt.idx else std.math.lossyCast(i64, moved);
        new_pt.targetIdx(clampToRange(idx_range, new_idx));
        new_pt.off = 0;
    }
    if (min_sig.dragging() or dragging(before)) new_pt.targetIdx(clampToRange(idx_range, new_pt.idx - 1));
    if (max_sig.dragging() or dragging(after)) new_pt.targetIdx(clampToRange(idx_range, new_pt.idx + 1));
    return new_pt;
}
