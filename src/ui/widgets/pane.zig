//! A floating pane: a clipped, bordered column at a given rectangle.
//!
//! After `ui_pane_begin` and `ui_pane_end` (`src/ui/ui_basic_widgets.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const core = @import("../core/__root__.zig");
const fnt = @import("rstd").rgl.font.cache;

const Bounds = core.Bounds;
const Box = core.Box;
const Signal = core.Signal;
const State = core.State;
const flag = core.box_flag;

/// Builds into the pane, its children as wide as it, until `paneEnd`
/// (`ui_pane_begin`); `rect` is within the parent.
pub fn paneBegin(ui: *State, rect: Bounds, string: []const u8) fnt.Error!*Box {
    _ = try ui.pushRect(rect);
    _ = try ui.setNext(.child_layout_axis, .y);
    const box = try ui.buildBoxFromString(flag.clickable | flag.clip | flag.draw_border | flag.draw_background, string);
    _ = ui.popRect();
    _ = try ui.push(.parent, box);
    _ = try ui.push(.pref_width, .pct(1, 0));
    return box;
}

/// `ui_pane_end`. Panics without its `paneBegin`.
pub fn paneEnd(ui: *State) Signal {
    _ = ui.pop(.pref_width);
    const box = ui.pop(.parent) orelse @panic("pane ended without its begin");
    return ui.signalFromBox(box);
}
