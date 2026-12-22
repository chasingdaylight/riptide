//! The call helper: a floating box under the place a call is typed, with
//! the signature of the function called, the parameter the cursor is in
//! underlined, and below it that parameter's documentation.
//!
//! After "build autocompletion callee info helper" in `rd_window_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The reference builds a label per
//! argument of a view's schema, its descriptions in tooltips; here the
//! signature is a server's text, cut around the active parameter.

const std = @import("std");
const core = @import("../core/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const PointF32 = core.PointF32;
const State = core.State;
const flag = core.box_flag;

pub const Call = struct {
    label: []const u8,
    /// The active parameter's bytes in `label`; empty for none.
    active_start: usize = 0,
    active_end: usize = 0,
    /// Of the active parameter, or else of the signature.
    documentation: []const u8 = "",
};

/// Builds the helper for `call` with its top left at `at`; its height, for
/// what floats below it. `code_font` is the signature's.
pub fn build(ui: *State, call: Call, at: PointF32, code_font: ?fnt.Tag) core.Error!f32 {
    const fs = ui.top(.font_size);
    const open_t = try ui.animate(.fromString(.zero, "autocomp_callee_helper_t"), 1, .{});
    const row_h = fs * 2;
    const padding = fs;
    _ = try ui.pushTag("floating");
    defer _ = ui.popTag();
    _ = try ui.setNext(.fixed_x, at.x);
    _ = try ui.setNext(.fixed_y, at.y);
    _ = try ui.setNext(.squish, 0.1 - 0.1 * open_t);
    _ = try ui.setNext(.transparency, 1 - open_t);
    _ = try ui.setNext(.pref_width, .childrenSum(1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.setNext(.child_layout_axis, .y);
    try ui.pushCornerRadius(fs * 0.25);
    const helper = try ui.buildBoxFromString(flag.draw_border | flag.draw_background | flag.draw_drop_shadow | flag.draw_background_blur |
        flag.squish_anchored | flag.clickable, "###top_level_window_callee_helper");
    ui.popCornerRadius();
    {
        _ = try ui.push(.parent, helper);
        defer _ = ui.pop(.parent);
        _ = try ui.spacer(.px(padding / 2, 1));
        _ = try ui.setNext(.pref_width, .childrenSum(1));
        _ = try ui.setNext(.pref_height, .px(row_h, 1));
        _ = try ui.rowBegin();
        _ = try ui.spacer(.px(padding, 1));
        {
            _ = try ui.push(.font, code_font orelse ui.top(.font));
            defer _ = ui.pop(.font);
            _ = try ui.push(.text_padding, 0);
            defer _ = ui.pop(.text_padding);
            _ = try ui.push(.pref_width, .textDim(0, 1));
            defer _ = ui.pop(.pref_width);
            const a = @min(call.active_start, call.label.len);
            const b = std.math.clamp(call.active_end, a, call.label.len);
            if (a > 0) _ = try widgets.label(ui, call.label[0..a]);
            if (b > a) {
                _ = try ui.setNextTag("good_pop");
                const arg = try ui.buildBoxFromString(flag.draw_text | flag.draw_side_bottom, "###active_arg");
                try ui.equipDisplayString(arg, call.label[a..b]);
            }
            if (b < call.label.len) _ = try widgets.label(ui, call.label[b..]);
        }
        _ = try ui.spacer(.px(padding, 1));
        _ = ui.rowEnd();
        if (call.documentation.len != 0) {
            _ = try ui.setNext(.pref_width, .childrenSum(1));
            _ = try ui.setNext(.pref_height, .childrenSum(1));
            _ = try ui.rowBegin();
            _ = try ui.spacer(.px(padding, 1));
            _ = try ui.setNext(.pref_width, .childrenSum(1));
            _ = try ui.setNext(.pref_height, .childrenSum(1));
            _ = try ui.columnBegin();
            _ = try ui.push(.pref_width, .textDim(10, 1));
            _ = try ui.pushTag("weak");
            var lines = std.mem.splitScalar(u8, call.documentation, '\n');
            while (lines.next()) |line| try widgets.labelMultiline(ui, fs * 50, std.mem.trimEnd(u8, line, "\r"));
            _ = ui.popTag();
            _ = ui.pop(.pref_width);
            _ = ui.columnEnd();
            _ = try ui.spacer(.px(padding, 1));
            _ = ui.rowEnd();
        }
        _ = try ui.spacer(.px(padding / 2, 1));
    }
    _ = ui.signalFromBox(helper);
    // the last build's height, as the reference counts its target's
    return @max(helper.rect.size().y, row_h + padding) * open_t;
}
