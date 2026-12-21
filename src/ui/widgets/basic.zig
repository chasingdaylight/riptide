//! Labels, buttons and dividers: a box or a few each.
//!
//! After `ui_divider`, `ui_label`, `ui_label_multiline`, `ui_button` and
//! `ui_hover_label` (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! formatting variants (`ui_labelf` and the like) are left out: format into
//! `buildArena()` first.

const core = @import("../core/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const Axis2 = core.Axis2;
const Signal = core.Signal;
const Size = core.Size;
const State = core.State;
const flag = core.box_flag;

/// A line across the parent's layout axis, in a box `size` long on it,
/// centered with an em of space at each end (`ui_divider`).
pub fn divider(ui: *State, size: Size) fnt.Error!void {
    const axis: Axis2 = if (ui.top(.parent)) |p| p.child_layout_axis else .x;
    _ = try ui.setNextPrefSize(axis, size);
    _ = try ui.setNext(.child_layout_axis, axis);
    const box = try ui.buildBoxFromKey(0, .zero);
    _ = try ui.push(.parent, box);
    defer _ = ui.pop(.parent);
    _ = try ui.spacer(.pct(0.5, 0.5));
    {
        _ = try ui.pushPrefSize(axis, ui.em(0.1, 1));
        defer _ = ui.popPrefSize(axis);
        _ = try ui.push(.background_color, try ui.colorFromName("border"));
        defer _ = ui.pop(.background_color);
        _ = try ui.setNext(.child_layout_axis, axis.flip());
        const spacing_parent = try ui.buildBoxFromKey(0, .zero);
        _ = try ui.push(.parent, spacing_parent);
        defer _ = ui.pop(.parent);
        _ = try ui.spacer(ui.em(1, 1));
        {
            _ = try ui.pushPrefSize(axis.flip(), .pct(1, 0));
            defer _ = ui.popPrefSize(axis.flip());
            _ = try ui.buildBoxFromKey(flag.draw_background, .zero);
        }
        _ = try ui.spacer(ui.em(1, 1));
    }
    _ = try ui.spacer(.pct(0.5, 0.5));
}

/// Text, without a key (`ui_label`).
pub fn label(ui: *State, string: []const u8) fnt.Error!Signal {
    const box = try ui.buildBoxFromString(flag.draw_text, "");
    try ui.equipDisplayString(box, string);
    return ui.signalFromBox(box);
}

/// `string` as labels of one line each, broken to fit `max` pixels in the
/// top font (`ui_label_multiline`); one label without a font. As in the
/// reference, the column box it makes first stays empty and the labels are
/// its siblings.
pub fn labelMultiline(ui: *State, max: f32, string: []const u8) fnt.Error!void {
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.buildBoxFromKey(0, .zero);
    const one: []const []const u8 = &.{string};
    const lines = if (ui.font_cache) |c| (if (ui.top(.font)) |f|
        try c.wrappedLines(ui.buildArena(), f, ui.top(.font_size), 0, ui.top(.tab_size), string, max)
    else
        one) else one;
    for (lines) |line| _ = try label(ui, line);
}

/// `ui_button`
pub fn button(ui: *State, string: []const u8) fnt.Error!Signal {
    const box = try ui.buildBoxFromString(flag.clickable | flag.draw_background | flag.draw_border |
        flag.draw_text | flag.draw_hot_effects | flag.draw_active_effects, string);
    return ui.signalFromBox(box);
}

/// Clickable text, bordered while hovered (`ui_hover_label`). As in the
/// reference, the border is added after the box is built, so it has no
/// color from the stacks or the theme.
pub fn hoverLabel(ui: *State, string: []const u8) fnt.Error!Signal {
    const box = try ui.buildBoxFromString(flag.clickable | flag.draw_text, string);
    const sig = ui.signalFromBox(box);
    if (sig.hovering()) box.flags |= flag.draw_border;
    return sig;
}
