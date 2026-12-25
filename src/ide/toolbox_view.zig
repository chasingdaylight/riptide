//! The toolbox view: Pointer and the kinds of control, one a row; the one
//! picked is the tool of the form last focused in a designer view, whose
//! next click on the form adds a control of that kind (Pointer adds none).
//! A click or the arrows pick one.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const kinds = @import("../form/kinds.zig");
const text_view = @import("text_view.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;

pub const name = "toolbox";

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
};

const kind_list = std.enums.values(kinds.Kind);

fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

/// The row of a tool, from 1: Pointer's is 1.
fn rowOf(tool: ?kinds.Kind) i64 {
    const kind = tool orelse return 1;
    return @intCast(2 + (std.mem.findScalar(kinds.Kind, kind_list, kind) orelse return 1));
}

fn toolOf(row: i64) ?kinds.Kind {
    if (row < 2) return null;
    return kind_list[@intCast(row - 2)];
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx) orelse return;
    const d = fr.targetDesign() orelse return text_view.message(ctx, "No form is open in a designer view.");
    const st = try ctx.state(TabState);
    const n: i64 = kind_list.len + 1;
    const row_h = @floor(s.top(.font_size) * 2.2);
    st.cursor[1] = rowOf(d.tool);
    const params: widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    // the arrows move the pick while the panel is focused
    _ = try s.push(.focus_active, .on);
    // the scroll offset settles toward its index
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var picked: ?i64 = if (sl.cursor_moved) st.cursor[1] else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const row = i + 1;
        const label = if (toolOf(row)) |k| k.info().label else "Pointer";
        _ = try s.setNext(.text_padding, s.top(.font_size));
        // the tool picked shows whether or not the toolbox has the focus
        const picked_flag = if (row == st.cursor[1]) flag.draw_background else 0;
        if (picked_flag != 0) _ = try s.setNextTag("pop");
        const box = try s.buildBoxFromPrint(flag.draw_text | flag.clickable | flag.draw_hot_effects | picked_flag, "{s}###tool_{d}", .{ label, row });
        const sig = s.signalFromBox(box);
        if (sig.clicked()) picked = row;
        pressed = pressed or sig.pressed();
    }
    sl.end(s);
    // a press on a row focuses the panel, as one on a view does
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    if (picked) |row| d.tool = toolOf(row);
}
