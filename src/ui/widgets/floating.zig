//! Floating views anchored in the window: their container, a box of text
//! beside one, and a rectangle kept inside the window.
//!
//! After "build all floating views" in `rd_window_frame` (the container of
//! an anchored floating view, and a rectangle forced inside the window;
//! `src/raddbg/raddbg_core.c`) and `ui_tooltip_begin` (`src/ui/ui_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const basic = @import("basic.zig");
const core = @import("../core/__root__.zig");

const Bounds = core.Bounds;
const State = core.State;
const flag = core.box_flag;

/// A floating view's container in `rect`, opening by `open_t`, as the
/// reference's "build all floating views" makes an anchored one.
pub fn container(ui: *State, rect: Bounds, open_t: f32, string: []const u8) core.Error!*core.Box {
    _ = try ui.pushRect(rect);
    defer _ = ui.popRect();
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.squish, 0.1 - 0.1 * open_t);
    _ = try ui.setNext(.transparency, 1 - open_t);
    try ui.pushCornerRadius(ui.top(.font_size) * 0.15);
    defer ui.popCornerRadius();
    return ui.buildBoxFromString(flag.clickable | flag.draw_border | flag.draw_background | flag.draw_background_blur |
        flag.round_children_by_parent | flag.disable_focus_overlay | flag.draw_drop_shadow | flag.squish_anchored, string);
}

/// A floating box at the next fixed place, sized by its children: `text`
/// broken into lines at most `max` pixels wide, in weak color, padded.
pub fn textBox(ui: *State, open_t: f32, max: f32, text: []const u8, string: []const u8) core.Error!void {
    _ = try ui.setNext(.pref_width, .childrenSum(1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.squish, 0.1 - 0.1 * open_t);
    _ = try ui.setNext(.transparency, 1 - open_t);
    try ui.pushCornerRadius(ui.top(.font_size) * 0.25);
    const box = try ui.buildBoxFromString(flag.draw_border | flag.draw_background | flag.draw_background_blur | flag.draw_drop_shadow | flag.squish_anchored, string);
    ui.popCornerRadius();
    _ = try ui.push(.parent, box);
    defer _ = ui.pop(.parent);
    const pad = ui.em(0.5, 1);
    _ = try ui.spacer(pad);
    _ = try ui.push(.pref_width, .textDim(10, 1));
    defer _ = ui.pop(.pref_width);
    _ = try ui.pushTag("weak");
    defer _ = ui.popTag();
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const l = std.mem.trimEnd(u8, line, "\r");
        if (l.len == 0) {
            _ = try ui.spacer(ui.em(0.5, 1));
        } else try basic.labelMultiline(ui, max, l);
    }
    _ = try ui.spacer(pad);
}

/// `rect` moved inside `window` on each axis.
pub fn insideWindow(rect: Bounds, window: Bounds) Bounds {
    var r = rect;
    inline for (.{ "x", "y" }) |a| {
        const max_delta = @field(r.max, a) - @field(window.max, a);
        const min_delta = @field(window.min, a) - @field(r.min, a);
        const delta = @max(min_delta, 0) - @max(max_delta, 0);
        @field(r.min, a) += delta;
        @field(r.max, a) += delta;
    }
    return r;
}
