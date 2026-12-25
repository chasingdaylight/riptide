//! The icon font on the interface's stacks, and labels of icons.
//!
//! After `RD_Font` for `RD_FontSlot_Icons` (`src/raddbg/raddbg_widgets.h`)
//! and `rd_error_label` (`src/raddbg/raddbg_widgets.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const core = @import("../core/__root__.zig");
const basic = @import("../widgets/basic.zig");
const draw = @import("rstd").rgl.drawlist;
const table = @import("table.zig");

const State = core.State;
const Signal = core.Signal;

/// The text that draws `kind` in the icon font (`rd_icon_kind_text_table`).
pub fn text(kind: table.Kind) []const u8 {
    return table.icons.get(kind).letter;
}

/// Pushes the icon font and its raster flags (`RD_Font(RD_FontSlot_Icons)`).
pub fn pushFont(ui: *State) core.Error!void {
    _ = try ui.push(.font, ui.iconFont());
    _ = try ui.push(.text_raster_flags, .{ .smooth = true });
}

pub fn popFont(ui: *State) void {
    _ = ui.pop(.text_raster_flags);
    _ = ui.pop(.font);
}

/// The icon font and its raster flags for the next box only.
pub fn setNextFont(ui: *State) core.Error!void {
    _ = try ui.setNext(.font, ui.iconFont());
    _ = try ui.setNext(.text_raster_flags, .{ .smooth = true });
}

/// Pushes the icon `kind` onto `list` in the weak text color with
/// `space` after it in `params`, as the reference's titles begin
/// (`rd_title_fstrs_from_cfg`); nothing without an icon font.
pub fn pushTitleIcon(ui: *State, list: *draw.FStrList, kind: table.Kind, params: draw.FStrParams, space: []const u8) std.mem.Allocator.Error!void {
    if (ui.iconFont() == null) return;
    _ = try ui.pushTag("weak");
    const color = try ui.colorFromName("text");
    _ = ui.popTag();
    try pushIcon(ui, list, kind, params, color);
    try list.push(ui.buildArena(), .{ .string = space, .params = params });
}

/// Pushes the icon `kind` onto `list` in `color`, at `params`' size.
pub fn pushIcon(ui: *State, list: *draw.FStrList, kind: table.Kind, params: draw.FStrParams, color: core.RGBAf32) std.mem.Allocator.Error!void {
    const font = ui.iconFont() orelse return;
    var p = params;
    p.font = font;
    p.raster_flags = .{ .smooth = true };
    p.color = color;
    try list.push(ui.buildArena(), .{ .string = text(kind), .params = p });
}

/// A label of the icon `kind`.
pub fn label(ui: *State, kind: table.Kind) core.Error!Signal {
    try setNextFont(ui);
    return basic.label(ui, text(kind));
}

/// A button of the icon `kind`, before the display part of `string`, its
/// key (`rd_icon_button`, without fuzzy matches).
pub fn button(ui: *State, kind: table.Kind, string: []const u8) core.Error!Signal {
    const display = core.displayPart(string);
    _ = try ui.setNext(.child_layout_axis, .x);
    const box = try ui.buildBoxFromString(core.box_flag.clickable | core.box_flag.draw_border | core.box_flag.draw_background |
        core.box_flag.draw_hot_effects | core.box_flag.draw_active_effects, string);
    {
        _ = try ui.push(.parent, box);
        defer _ = ui.pop(.parent);
        const edge: core.Size = if (display.len == 0) .pct(1, 0) else ui.em(1, 1);
        _ = try ui.spacer(edge);
        {
            _ = try ui.pushTag("weak");
            defer _ = ui.popTag();
            _ = try ui.setNext(.text_alignment, .center);
            _ = try ui.setNext(.pref_width, ui.em(2, 1));
            _ = try ui.setNext(.pref_height, .pct(1, 0));
            _ = try ui.setNext(.flags, ui.top(.flags) | core.box_flag.disable_text_trunc);
            _ = try label(ui, kind);
        }
        if (display.len != 0) {
            _ = try ui.setNext(.pref_width, .pct(1, 0));
            _ = try basic.label(ui, display);
        }
        _ = try ui.spacer(edge);
    }
    return ui.signalFromBox(box);
}

/// `string` after a warning icon (`rd_error_label`).
pub fn errorLabel(ui: *State, string: []const u8) core.Error!Signal {
    const box = try ui.buildBoxFromKey(0, .zero);
    const sig = ui.signalFromBox(box);
    _ = try ui.push(.parent, box);
    defer _ = ui.pop(.parent);
    {
        _ = try ui.pushTag("weak");
        defer _ = ui.popTag();
        _ = try ui.setNext(.text_alignment, .center);
        _ = try ui.setNext(.pref_width, ui.em(2.25, 1));
        _ = try label(ui, .warning_big);
    }
    _ = try ui.setNext(.pref_width, .textDim(10, 0));
    _ = try basic.label(ui, string);
    return sig;
}
