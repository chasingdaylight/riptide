//! A lister's row: a command's icon, display name and description, with
//! the parts of what was typed highlighted, and its bindings at the right.
//!
//! After the parts of `rd_cell` that build a row's name and description
//! and its bindings (`src/raddbg/raddbg_widgets.c`), and the description
//! shown only in rows taller than 3.5 ems (`src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const binding_buttons = @import("binding_buttons.zig");
const core = @import("../core/__root__.zig");
const icons = @import("../icons/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const Availability = @import("Availability.zig");
const Item = @import("Item.zig");
const Spec = @import("Spec.zig");
const rstd = @import("rstd");

const State = core.State;
const flag = core.box_flag;
const fnt = rstd.rgl.font.cache;
const fuzzy = rstd.rgl.drawlist.fuzzy;

pub const Context = struct {
    bindings: binding_buttons.Context,
    /// The description's and the bindings' font.
    main_font: ?fnt.Tag = null,
    /// Whether its command can run, and is on.
    status: Availability.Status = .{},
};

/// The row of `spec`, `row_h` tall, highlighted when `selected`; whether
/// it was clicked.
pub fn row(ui: *State, ctx: Context, spec: *const Spec, needle: []const u8, selected: bool, row_h: f32) core.Error!bool {
    const arena = ui.buildArena();
    const fs = ui.top(.font_size);
    _ = try ui.push(.focus_hot, if (selected) .on else .off);
    _ = try ui.push(.focus_active, .off);
    defer {
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
    }
    if (!ctx.status.enabled) _ = try ui.pushTag("weak");
    defer if (!ctx.status.enabled) {
        _ = ui.popTag();
    };
    const disabled: core.BoxFlags = if (ctx.status.enabled) 0 else flag.disabled;
    _ = try ui.setNext(.child_layout_axis, .x);
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    const box = try ui.buildBoxFromPrint(disabled | flag.mouse_clickable | flag.click_to_focus | flag.disable_focus_border, "###row_{s}", .{spec.name});
    _ = try ui.push(.parent, box);
    // the row is selected, not its buttons
    _ = try ui.push(.focus_hot, .none);
    defer _ = ui.pop(.focus_hot);

    // the name and description
    _ = try ui.spacer(ui.em(1, 1));
    // the icon, or the check of a command that can be on
    if (ctx.status.checked != null or spec.icon != null) {
        _ = try ui.setNext(.pref_width, ui.em(2, 1));
        _ = try ui.setNext(.text_alignment, .center);
        if (ctx.status.checked) |on| {
            if (on) _ = try icons.label(ui, Availability.check_icon) else _ = try widgets.label(ui, "");
        } else if (spec.icon) |kind| {
            _ = try ui.setNextTag("weak");
            _ = try icons.label(ui, kind);
        }
    }
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    _ = try ui.setNext(.child_layout_axis, .y);
    const lhs = try ui.buildBoxFromString(0, "lhs_box");
    {
        _ = try ui.push(.parent, lhs);
        defer _ = ui.pop(.parent);
        _ = try ui.spacer(ui.em(3, 0));
        _ = try ui.push(.pref_width, .pct(1, 0));
        _ = try ui.push(.pref_height, .pct(1, 0));
        defer {
            _ = ui.pop(.pref_height);
            _ = ui.pop(.pref_width);
        }
        _ = try ui.rowBegin();
        const name = try ui.buildBoxFromKey(flag.draw_text, .zero);
        try ui.equipDisplayString(name, spec.display_name);
        if (needle.len != 0) try ui.equipFuzzyMatchRanges(name, (try fuzzy.find(arena, needle, spec.display_name)).ranges);
        _ = ui.rowEnd();
        if (row_h > fs * 3.5 and spec.description.len != 0) {
            _ = try ui.push(.font, ctx.main_font orelse ui.top(.font));
            _ = try ui.push(.font_size, fs * 0.85);
            defer {
                _ = ui.pop(.font_size);
                _ = ui.pop(.font);
            }
            _ = try ui.rowBegin();
            const desc = (try widgets.label(ui, spec.description)).box;
            try ui.equipFuzzyMatchRanges(desc, (try fuzzy.find(arena, needle, spec.description)).ranges);
            _ = ui.rowEnd();
        }
        _ = try ui.spacer(ui.em(3, 0));
    }

    // the bindings
    {
        _ = try ui.push(.font, ctx.main_font orelse ui.top(.font));
        defer _ = ui.pop(.font);
        _ = try ui.push(.pref_width, .childrenSum(1));
        defer _ = ui.pop(.pref_width);
        const pad = ui.topPxHeight() * 0.2;
        _ = try ui.columnBegin();
        _ = try ui.spacer(.px(pad, 1));
        _ = try ui.push(.pref_height, .pct(1, 0));
        _ = try ui.rowBegin();
        _ = try ui.spacer(ui.em(1, 1));
        try binding_buttons.bindingButtons(ui, ctx.bindings, spec.name, needle, std.math.maxInt(usize), .{ .add_new = true });
        _ = try ui.spacer(ui.em(1, 1));
        _ = ui.rowEnd();
        _ = ui.pop(.pref_height);
        _ = try ui.spacer(.px(pad, 1));
        _ = ui.columnEnd();
    }

    _ = ui.pop(.parent);
    return ui.signalFromBox(box).clicked();
}

/// The row of `item`, highlighted when `selected`: its name
/// and, smaller and weaker, its detail, with the parts of what was typed
/// highlighted, as `rd_title_fstrs_from_file_path` shows a file with its
/// folder; whether it was clicked.
pub fn itemRow(ui: *State, item: *const Item, needle: []const u8, selected: bool) core.Error!bool {
    const arena = ui.buildArena();
    _ = try ui.push(.focus_hot, if (selected) .on else .off);
    _ = try ui.push(.focus_active, .off);
    defer {
        _ = ui.pop(.focus_active);
        _ = ui.pop(.focus_hot);
    }
    _ = try ui.setNext(.child_layout_axis, .x);
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    const box = try ui.buildBoxFromPrint(flag.mouse_clickable | flag.click_to_focus | flag.disable_focus_border, "###item_{s}_{s}", .{ item.command, item.string });
    _ = try ui.push(.parent, box);
    defer _ = ui.pop(.parent);
    _ = try ui.push(.focus_hot, .none);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.push(.pref_height, .pct(1, 0));
    defer _ = ui.pop(.pref_height);
    _ = try ui.spacer(ui.em(1, 1));
    _ = try ui.setNext(.pref_width, .textDim(1, 1));
    const name = try ui.buildBoxFromKey(flag.draw_text, .zero);
    try ui.equipDisplayString(name, item.name);
    if (needle.len != 0) try ui.equipFuzzyMatchRanges(name, (try fuzzy.find(arena, needle, item.name)).ranges);
    if (item.detail.len != 0) {
        _ = try ui.spacer(ui.em(1, 1));
        _ = try ui.pushTag("weak");
        defer _ = ui.popTag();
        _ = try ui.push(.font_size, ui.top(.font_size) * 0.9);
        defer _ = ui.pop(.font_size);
        _ = try ui.setNext(.pref_width, .pct(1, 0));
        const detail = (try widgets.label(ui, item.detail)).box;
        if (needle.len != 0) try ui.equipFuzzyMatchRanges(detail, (try fuzzy.find(arena, needle, item.detail)).ranges);
    }
    return ui.signalFromBox(box).clicked();
}
