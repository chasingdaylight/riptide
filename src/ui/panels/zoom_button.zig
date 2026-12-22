//! The button at the end of the focused panel's tab bar that zooms the
//! panel, or undoes its zoom, with a tooltip naming its command.
//!
//! After "build zoom button" in the "panel leaf UI" part of
//! `rd_window_frame` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Its icons
//! are the main font's characters here, at the font's size rather than the
//! icon font's 65 percent, as they are smaller in it.

const cmds = @import("../commands/__root__.zig");
const core = @import("../core/__root__.zig");
const leaf = @import("leaf.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");

const State = core.State;
const flag = core.box_flag;

/// The reference's `Window` icon, shown while the panel is not zoomed.
pub const zoom_icon = "\u{25A1}";
/// Its `WindowRestore` icon, shown while it is.
pub const restore_icon = "\u{25A0}";

pub fn build(frame: *Frame, ui: *State, panel: *const Panel, r: leaf.Rects) core.Error!void {
    const vh = r.tab_height;
    const bar = r.tab_bar;
    _ = try ui.push(.text_alignment, .center);
    defer _ = ui.pop(.text_alignment);
    _ = try ui.pushTag(".");
    defer _ = ui.popTag();
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.pushRect(.{ .min = .{ .x = bar.max.x - vh, .y = bar.min.y }, .max = bar.max });
    const container = try ui.buildBoxFromString(0, "###zoom_panel");
    _ = ui.popRect();
    _ = try ui.push(.parent, container);
    defer _ = ui.pop(.parent);
    _ = try ui.spacer(.px(if (panel.tab_side == .max) r.tab_bar_height - vh - 1 else 1, 1));

    _ = try ui.push(.pref_width, .px(vh, 1));
    _ = try ui.push(.pref_height, .px(vh, 1));
    try ui.pushCornerRadius((vh - vh / 4) / 3);
    _ = try ui.push(.visual_margin_x, vh / 5);
    _ = try ui.push(.visual_margin_y, vh / 5);
    _ = try ui.pushTag("implicit");
    _ = try ui.pushTag("weak");
    const zoomed = if (frame.tree.zoom_root) |z| z == panel else false;
    const box = try ui.buildBoxFromPrint(flag.draw_text | flag.draw_border | flag.draw_background | flag.draw_hot_effects |
        flag.draw_active_effects | flag.clickable | flag.disable_text_trunc, "{s}##zoom_panel_button_{d}", .{ if (zoomed) restore_icon else zoom_icon, panel.id });
    _ = ui.popTag();
    _ = ui.popTag();
    _ = ui.pop(.visual_margin_y);
    _ = ui.pop(.visual_margin_x);
    ui.popCornerRadius();
    _ = ui.pop(.pref_height);
    _ = ui.pop(.pref_width);

    const sig = ui.signalFromBox(box);
    if (sig.pressed()) try frame.push(.toggle_zoom_panel, .{ .panel = panel.id });
    if (sig.hovering()) {
        try ui.tooltipBegin();
        ui.tooltip_anchor_key = box.key;
        _ = try ui.setNext(.pref_width, .childrenSum(1));
        _ = try ui.rowBegin();
        _ = try ui.setNext(.pref_width, .textDim(10, 1));
        _ = try ui.buildBoxFromString(flag.draw_text, "Toggle Zoom Panel");
        if (frame.bindings) |ctx| try cmds.binding_buttons.bindingButtons(ui, ctx, "toggle_zoom_panel", "", 1, .{ .no_edit = true });
        _ = ui.rowEnd();
        try ui.tooltipEnd();
    }
}
