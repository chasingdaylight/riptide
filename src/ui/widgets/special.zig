//! Buttons with an icon: the expander of a tree row and the header of a
//! sortable column.
//!
//! After `ui_expander` and `ui_sort_header` (`src/ui/ui_basic_widgets.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools. Their icons are the characters `v`, `>` and `^` in the icon
//! font, as in the reference.

const basic = @import("basic.zig");
const core = @import("../core/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const Signal = core.Signal;
const State = core.State;
const flag = core.box_flag;

/// `ui_expander`
pub fn expander(ui: *State, is_expanded: bool, string: []const u8) fnt.Error!Signal {
    _ = try ui.setNext(.hover_cursor, .hand_point);
    _ = try ui.setNext(.text_alignment, .center);
    _ = try ui.setNext(.font, ui.iconFont());
    const box = try ui.buildBoxFromString(flag.clickable | flag.draw_text, string);
    try ui.equipDisplayString(box, if (is_expanded) "v" else ">");
    return ui.signalFromBox(box);
}

/// The header's text, after an arrow when `sorting` (`ui_sort_header`).
pub fn sortHeader(ui: *State, sorting: bool, ascending: bool, string: []const u8) fnt.Error!Signal {
    _ = try ui.setNext(.child_layout_axis, .x);
    _ = try ui.setNext(.hover_cursor, .hand_point);
    const box = try ui.buildBoxFromString(flag.clickable | flag.draw_background | flag.draw_active_effects, string);
    {
        _ = try ui.push(.parent, box);
        defer _ = ui.pop(.parent);
        if (sorting) {
            _ = try ui.setNext(.pref_width, ui.em(1.8, 1));
            _ = try ui.setNext(.text_alignment, .center);
            _ = try ui.setNext(.font, ui.iconFont());
            const icon = try ui.buildBoxFromString(flag.draw_text, "");
            try ui.equipDisplayString(icon, if (ascending) "^" else "v");
        }
        _ = try basic.label(ui, string);
    }
    return ui.signalFromBox(box);
}
