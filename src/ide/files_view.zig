//! The Files view: the project's folder as a tree, folders first, each row
//! indented by its depth with a line at each level, a folder's row with
//! its expander; a click on a folder opens or closes it, and one on a file
//! opens it in a text tab. The folder is read again when the IDE writes a
//! file and when the window is activated, which shows files written since,
//! by RIPTIDE or another program.
//!
//! The rows after the indentation and expander of `rd_cell`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; the expander's icon is the fold
//! mark of the editor, as there is no icon font.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const Tree = @import("../project/Tree.zig");

const core = ui.core;
const flag = core.box_flag;
const Context = ui.panels.View.Context;

/// A Files tab's scrolling and selected row.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
};

/// Builds the view: a row a folder or file, in a list that scrolls, by its
/// bar or the wheel, and whose selected row the arrows move and Return
/// opens or closes while the panel has the focus.
pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const io = fr.io orelse return;
    const project = try fr.projects.get(io);
    const rows = try project.tree.rows(s.buildArena(), io);
    const st = try ctx.state(TabState);
    const fs = s.top(.font_size);
    const row_h = @floor(fs * 2.2);
    var dim = ctx.rect.size();
    if (project.tree.root.failed) {
        _ = try s.setNext(.pref_height, .px(row_h, 1));
        _ = try s.setNext(.text_padding, fs);
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, "This folder cannot be read.");
        dim.y = @max(0, dim.y - row_h);
    }
    const n: i64 = @intCast(rows.len);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = dim,
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    // the scroll offset settles toward its index
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const sig = try row(s, rows[index], i + 1 == st.cursor[1], ctx.tab.id, i);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    // a press on a row focuses the panel, as one on a view does
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const r = rows[chosen orelse return];
    if (r.node.is_dir) {
        r.node.open = !r.node.open;
        return;
    }
    try fr.queue.push("open", .{ .string = r.path });
}

/// The row of `r`: its indentation, its expander or the room of one, and
/// its name; whether it was clicked.
fn row(s: *core.State, r: Tree.Row, selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
    const fs = s.top(.font_size);
    if (selected) _ = try s.setNextTag("pop") else if (!r.node.is_dir) _ = try s.setNextTag("weak");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##file_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.spacer(.px(fs * 0.5, 1));
    for (0..r.depth) |_| {
        _ = try s.setNext(.flags, flag.draw_side_left);
        _ = try s.spacer(s.em(1, 1));
    }
    _ = try s.setNext(.pref_width, s.em(1.5, 1));
    _ = try s.setNext(.text_alignment, .center);
    _ = try s.setNext(.flags, flag.draw_side_left);
    _ = try ui.widgets.label(s, if (!r.node.is_dir) "" else if (r.node.open) "\u{25BC}" else "\u{25BA}");
    _ = try s.setNext(.text_padding, fs * 0.5);
    _ = try s.setNext(.pref_width, .textDim(1, 1));
    _ = try ui.widgets.label(s, try s.buildArena().print("{s}{s}", .{ r.node.name, if (r.node.is_dir) "/" else "" }));
    return s.signalFromBox(box);
}
