//! The tooltip of a color being picked: a swatch, its hex code, and its
//! channels as RGB and HSV, with alpha when it has one.
//!
//! After `ui_do_color_tooltip_hsv` and `ui_do_color_tooltip_hsva`
//! (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; one function, as the two differ only
//! by alpha.

const std = @import("std");
const rgl = @import("rstd").rgl;
const basic = @import("basic.zig");
const core = @import("../core/__root__.zig");

const HSVAf32 = rgl.color.HSVAf32;
const State = core.State;
const flag = core.box_flag;
const fnt = rgl.font.cache;
const srgb = rgl.color.SrgbStd.gamma_law;

fn byte(c: f32) u8 {
    return std.math.lossyCast(u8, c * 255);
}

/// A tooltip for the color `h`, `s`, `v` and, if given, `alpha`.
pub fn colorTooltip(ui: *State, h: f32, s: f32, v: f32, alpha: ?f32) fnt.Error!void {
    try ui.tooltipBegin();
    try body(ui, h, s, v, alpha);
    try ui.tooltipEnd();
}

fn body(ui: *State, h: f32, s: f32, v: f32, alpha: ?f32) fnt.Error!void {
    const rgba = (HSVAf32{ .h = h, .s = s, .v = v, .a = alpha orelse 1 }).toRGBAf32();
    const arena = ui.buildArena();
    _ = try ui.spacer(ui.em(2, 1));

    // the swatch, centered
    {
        _ = try ui.push(.pref_width, ui.em(22, 1));
        defer _ = ui.pop(.pref_width);
        _ = try ui.push(.pref_height, ui.em(6, 1));
        defer _ = ui.pop(.pref_height);
        _ = try ui.rowBegin();
        defer _ = ui.rowEnd();
        _ = try ui.spacer(.pct(1, 0));
        {
            _ = try ui.push(.background_color, rgba.toLinear(srgb));
            defer _ = ui.pop(.background_color);
            try ui.pushCornerRadius(4);
            defer ui.popCornerRadius();
            _ = try ui.push(.pref_width, ui.em(6, 1));
            defer _ = ui.pop(.pref_width);
            _ = try ui.push(.pref_height, ui.em(6, 1));
            defer _ = ui.pop(.pref_height);
            _ = try ui.buildBoxFromString(flag.draw_border | flag.draw_background, "");
        }
        _ = try ui.spacer(.pct(1, 0));
    }
    _ = try ui.spacer(ui.em(0.3, 1));

    {
        _ = try ui.push(.pref_width, ui.em(22, 1));
        defer _ = ui.pop(.pref_width);
        _ = try ui.push(.text_alignment, .center);
        defer _ = ui.pop(.text_alignment);
        const rgb_hex = try arena.print("Hex: #{x:0>2}{x:0>2}{x:0>2}", .{ byte(rgba.r), byte(rgba.g), byte(rgba.b) });
        const hex = if (alpha) |a| try arena.print("{s}{x:0>2}", .{ rgb_hex, byte(a) }) else rgb_hex;
        _ = try basic.label(ui, hex);
    }
    _ = try ui.spacer(ui.em(0.3, 1));
    try channels(ui, h, s, v, rgba, alpha != null);
    _ = try ui.spacer(ui.em(2, 1));
}

/// The channels, two columns of labels.
fn channels(ui: *State, h: f32, s: f32, v: f32, rgba: core.RGBAf32, has_alpha: bool) fnt.Error!void {
    const arena = ui.buildArena();
    _ = try ui.push(.pref_width, ui.em(22, 1));
    defer _ = ui.pop(.pref_width);
    _ = try ui.push(.pref_height, .childrenSum(1));
    defer _ = ui.pop(.pref_height);
    _ = try ui.rowBegin();
    defer _ = ui.rowEnd();
    const names = [2][4][]const u8{ .{ "Red", "Green", "Blue", "Alpha" }, .{ "Hue", "Sat", "Val", "Alpha" } };
    const values = [2][4]f32{ .{ rgba.r, rgba.g, rgba.b, rgba.a }, .{ h, s, v, rgba.a } };
    const count: usize = if (has_alpha) 4 else 3;
    for (names, values) |column_names, column_values| {
        _ = try ui.push(.pref_width, .pct(1, 0));
        defer _ = ui.pop(.pref_width);
        _ = try ui.columnBegin();
        defer _ = ui.columnEnd();
        _ = try ui.push(.pref_height, ui.em(1.8, 1));
        defer _ = ui.pop(.pref_height);
        for (column_names[0..count], column_values[0..count]) |name, value| {
            _ = try basic.label(ui, try arena.print("{s}: {d:.2}", .{ name, value }));
        }
    }
}
