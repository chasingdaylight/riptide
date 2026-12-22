//! The hover box: a floating box under the text the mouse rests on, with
//! the notes of that place (a problem's message, in its severity's color)
//! and what a language server says of it, in the code's font.
//!
//! After the hover evaluation of `rd_window_frame` (its place at the
//! expression's baseline, 70 ems wide at most, and kept inside the window
//! across; `src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference shows an expression's value in a watch view; here it is text.

const std = @import("std");
const core = @import("../core/__root__.zig");
const notes = @import("notes.zig");
const widgets = @import("../widgets/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const Bounds = core.Bounds;
const PointF32 = core.PointF32;
const State = core.State;
const flag = core.box_flag;

pub const Hover = struct {
    notes: []const notes.Note = &.{},
    /// A server's text, its Markdown fences left out.
    text: []const u8 = "",
};

/// Builds the box for `hover` with its top left at `at`, inside `window`
/// across; whether the mouse is over it. `code_font` is the text's.
pub fn build(ui: *State, hover: Hover, at: PointF32, window: Bounds, code_font: ?fnt.Tag) core.Error!bool {
    const fs = ui.top(.font_size);
    const max = @floor(70 * fs);
    const open_t = try ui.animate(.fromString(.zero, "hover_eval_open"), 1, .{});
    _ = try ui.pushTag("floating");
    defer _ = ui.popTag();
    _ = try ui.setNext(.fixed_x, at.x);
    _ = try ui.setNext(.fixed_y, at.y);
    _ = try ui.setNext(.pref_width, .childrenSum(1));
    _ = try ui.setNext(.pref_height, .childrenSum(1));
    _ = try ui.setNext(.child_layout_axis, .y);
    _ = try ui.setNext(.squish, 0.1 - 0.1 * open_t);
    _ = try ui.setNext(.transparency, 1 - open_t);
    try ui.pushCornerRadius(fs * 0.15);
    const box = try ui.buildBoxFromString(flag.clickable | flag.draw_border | flag.draw_background | flag.draw_background_blur |
        flag.draw_drop_shadow | flag.squish_anchored, "###hover_eval");
    ui.popCornerRadius();
    // kept inside the window across, by its width in the last build
    box.fixed_position.x = widgets.insideWindow(.{ .min = at, .max = .{ .x = at.x + box.rect.size().x, .y = at.y } }, window).min.x;
    {
        _ = try ui.push(.parent, box);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_width, .textDim(10, 1));
        defer _ = ui.pop(.pref_width);
        const pad = ui.em(0.5, 1);
        _ = try ui.spacer(pad);
        for (hover.notes) |n| {
            _ = try ui.pushTag(n.severity.tag());
            defer _ = ui.popTag();
            try lines(ui, max, n.message);
        }
        if (hover.text.len != 0) {
            if (hover.notes.len != 0) _ = try ui.spacer(pad);
            _ = try ui.push(.font, code_font orelse ui.top(.font));
            defer _ = ui.pop(.font);
            try lines(ui, max, hover.text);
        }
        _ = try ui.spacer(pad);
    }
    return ui.signalFromBox(box).mouseOver();
}

/// `text`'s lines, each broken to fit `max`, a fence's line left out.
fn lines(ui: *State, max: f32, text: []const u8) core.Error!void {
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (std.mem.startsWith(u8, line, "```")) continue;
        _ = try ui.push(.pref_height, ui.em(1.5, 1));
        defer _ = ui.pop(.pref_height);
        if (line.len == 0) {
            _ = try ui.spacer(ui.em(0.5, 1));
        } else {
            try widgets.labelMultiline(ui, max, line);
        }
    }
}
