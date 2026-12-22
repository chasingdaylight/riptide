//! A command's bindings as buttons, each its keys' names: clicked, the
//! next key pressed becomes the binding (`Rebind`); a binding another
//! command has too is marked and its tooltip names them. A last button
//! adds a binding.
//!
//! After `rd_cmd_binding_buttons` (`src/raddbg/raddbg_widgets.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! The reference's icons (delete, add, warning) are text here, as there
//! is no icon font yet, and a reserved binding clicked does nothing where
//! the reference logs an error.

const std = @import("std");
const fuzzy = @import("rstd").rgl.drawlist.fuzzy;
const core = @import("../core/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const KeyMap = @import("KeyMap.zig");
const Rebind = @import("Rebind.zig");
const Spec = @import("Spec.zig");

const State = core.State;
const flag = core.box_flag;

/// `RD_CmdBindingButtonFlags`
pub const Flags = struct {
    /// The buttons only show the bindings.
    no_edit: bool = false,
    add_new: bool = false,
};

/// What the buttons read and change.
pub const Context = struct {
    key_map: *KeyMap,
    /// For the names of the commands a binding conflicts with.
    specs: []const Spec,
    rebind: *Rebind,
};

/// The buttons of up to `limit` bindings of the command `name`, with the
/// parts of `filter` found in them highlighted.
pub fn bindingButtons(ui: *State, ctx: Context, name: []const u8, filter: []const u8, limit: usize, flags: Flags) core.Error!void {
    const arena = ui.buildArena();
    const indices = try ctx.key_map.indicesOf(arena, name);
    try ui.pushCornerRadius(ui.top(.font_size) * 0.5);
    defer ui.popCornerRadius();
    for (indices, 0..) |index, n| {
        if (n >= limit) break;
        _ = try ui.spacer(ui.em(1, 1));
        const binding = ctx.key_map.entries.items[index].binding;
        const rebinding = ctx.rebind.isFor(name, index);
        var has_conflicts = false;
        for (ctx.key_map.entries.items) |e| {
            if (e.binding.eql(binding) and !std.mem.eql(u8, e.name, name)) has_conflicts = true;
        }
        const string = try binding.string(arena);
        const matches = if (filter.len != 0) try fuzzy.find(arena, filter, string) else fuzzy.Matches{};

        if (has_conflicts) {
            _ = try ui.setNextTag("bad_pop");
        } else if (rebinding) {
            _ = try ui.setNextTag("pop");
        }
        _ = try ui.setNext(.text_alignment, .center);
        _ = try ui.setNext(.group_key, .zero);
        _ = try ui.setNext(.pref_width, .textDim(ui.top(.font_size), 1));
        var box_flags = flag.draw_text | flag.draw_active_effects | flag.draw_hot_effects | flag.draw_border | flag.draw_background;
        if (!flags.no_edit) box_flags |= flag.clickable;
        const box = try ui.buildBoxFromPrint(box_flags, "{s}###bind_btn_{s}_{d}_{x}", .{ string, name, @backingInt(binding.key), binding.modifiers });
        try ui.equipFuzzyMatchRanges(box, matches.ranges);

        const sig = ui.signalFromBox(box);
        if (!ctx.rebind.active and sig.clicked()) {
            // Escape and Delete alone are kept: they end a change
            const reserved = (binding.key == .esc or binding.key == .delete) and binding.modifiers == 0;
            if (!reserved) ctx.rebind.start(name, index);
        } else if (ctx.rebind.active and sig.clicked()) {
            ctx.rebind.active = false;
        }
        if (sig.hovering() and has_conflicts) {
            try ui.tooltipBegin();
            _ = try ui.setNext(.pref_width, .childrenSum(1));
            _ = try widgets.label(ui, "This binding conflicts with those for:");
            for (ctx.key_map.entries.items) |e| {
                if (!e.binding.eql(binding) or std.mem.eql(u8, e.name, name)) continue;
                _ = try widgets.label(ui, if (Spec.fromName(ctx.specs, e.name)) |s| s.display_name else e.name);
            }
            try ui.tooltipEnd();
        }

        if (rebinding) {
            _ = try ui.push(.pref_width, ui.em(2.5, 1));
            defer _ = ui.pop(.pref_width);
            _ = try ui.pushTag("bad_pop");
            defer _ = ui.popTag();
            _ = try ui.setNext(.group_key, .zero);
            _ = try ui.setNext(.text_alignment, .center);
            const del = try ui.buildBoxFromString(flag.clickable | flag.draw_text | flag.draw_border | flag.draw_background |
                flag.draw_hot_effects | flag.draw_active_effects, "\u{d7}###delete_binding");
            if (ui.signalFromBox(del).clicked()) {
                ctx.key_map.removeAt(index);
                ctx.rebind.active = false;
                // the indices after it moved
                break;
            }
        }
    }

    if (flags.add_new) {
        const adding = ctx.rebind.isFor(name, null);
        _ = try ui.spacer(ui.em(1, 1));
        if (adding) _ = try ui.setNextTag("pop");
        _ = try ui.setNext(.text_alignment, .center);
        _ = try ui.setNext(.group_key, .zero);
        _ = try ui.setNext(.pref_width, .textDim(ui.top(.font_size) * 1.5, 1));
        const box = try ui.buildBoxFromString(flag.draw_text | flag.clickable | flag.draw_active_effects | flag.draw_hot_effects |
            flag.draw_border | flag.draw_background, "+###add_binding");
        const sig = ui.signalFromBox(box);
        if (sig.hovering()) {
            try ui.tooltipBegin();
            ui.tooltip_anchor_key = box.key;
            _ = try ui.setNext(.pref_width, .textDim(10, 1));
            _ = try widgets.label(ui, "Add New Binding");
            try ui.tooltipEnd();
        }
        if (sig.clicked()) {
            if (!adding) ctx.rebind.start(name, null) else ctx.rebind.active = false;
        }
    }
}
