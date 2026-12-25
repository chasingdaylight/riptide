//! The toggle switch: a rounded track with a knob that slides to the right
//! and colors the track while it is on; a press flips it.
//!
//! After the "build toggle-switch" part of `rd_cell`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const core = @import("../core/__root__.zig");
const icons = @import("../icons/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const Key = core.Key;
const Signal = core.Signal;
const State = core.State;
const flag = core.box_flag;

/// A switch keyed by `string`, as tall as the row it is in; its signal is
/// pressed when it is to flip, which the caller does.
pub fn toggleSwitch(ui: *State, on: bool, string: []const u8) fnt.Error!Signal {
    const key: Key = .fromString(ui.activeSeedKey(), string);
    const target: f32 = if (on) 1 else 0;
    const t = try ui.animate(.fromString(key, "toggled"), target, .{ .initial = target, .rate = ui.animation_info.menu_animation_rate });
    const fs = ui.top(.font_size);
    const height = @ceil(fs * 1.75);
    const padding = @max(0, @ceil((ui.topPxHeight() - height) / 2));

    _ = try ui.setNext(.pref_width, .childrenSum(1));
    _ = try ui.setNext(.pref_height, .pct(1, 0));
    _ = try ui.columnBegin();
    defer _ = ui.columnEnd();
    _ = try ui.spacer(.px(padding, 1));
    _ = try ui.setNext(.pref_height, .px(height, 1));
    _ = try ui.rowBegin();
    defer _ = ui.rowEnd();

    _ = try ui.setNext(.pref_width, ui.em(3.5, 1));
    _ = try ui.setNext(.pref_height, .px(height, 1));
    try ui.pushCornerRadius(@floor(height / 2 - 1));
    if (on) _ = try ui.setNextTag("good_pop");
    _ = try ui.setNext(.child_layout_axis, .x);
    const track = try ui.buildBoxFromKey(flag.draw_hot_effects | flag.draw_border | flag.draw_background | flag.clickable, key);
    ui.popCornerRadius();
    {
        _ = try ui.push(.parent, track);
        defer _ = ui.pop(.parent);
        // the check, shown as the knob slides over
        try icons.setNextFont(ui);
        _ = try ui.setNext(.pref_width, .pct(t, 0));
        _ = try ui.setNext(.transparency, 1 - t);
        _ = try ui.buildBoxFromString(flag.disable_text_trunc | (if (t > 0.001) flag.draw_text else 0), icons.text(.check));
        const inset = @floor(fs * 0.35);
        const knob = @ceil(height - inset * 2) - 1;
        _ = try ui.setNext(.pref_width, .px(height, 1));
        _ = try ui.setNext(.pref_height, .px(height, 1));
        _ = try ui.columnBegin();
        _ = try ui.spacer(.px(inset, 1));
        _ = try ui.setNext(.pref_height, .px(knob, 1));
        _ = try ui.rowBegin();
        _ = try ui.spacer(.px(inset, 1));
        _ = try ui.setNext(.pref_width, .px(knob, 1));
        _ = try ui.setNext(.pref_height, .px(knob, 1));
        try ui.pushCornerRadius(@floor(knob / 2 - 1));
        _ = try ui.setNext(.background_color, try ui.colorFromName("text"));
        _ = try ui.buildBoxFromKey(flag.draw_background | flag.draw_drop_shadow, .zero);
        ui.popCornerRadius();
        _ = ui.rowEnd();
        _ = ui.columnEnd();
        _ = try ui.spacer(.pct(1 - t, 0));
    }
    return ui.signalFromBox(track);
}
