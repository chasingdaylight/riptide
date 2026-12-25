//! The Help menu: the program's name, and a button that opens the palette
//! with its binding.
//!
//! After the help menu of `rd_window_frame` (`src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools. The reference's icon and its link for reporting bugs are not
//! here, and its button reads "Search for commands & settings".

const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const State = core.State;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;

/// The menu's contents, between `beginCtxMenu` and `endCtxMenu`.
pub fn build(frame: *Frame, s: *State) core.Error!void {
    const fs = s.top(.font_size);
    {
        _ = try s.push(.text_alignment, .center);
        defer _ = s.pop(.text_alignment);
        _ = try s.pushTag("weak");
        defer _ = s.popTag();
        _ = try s.rowBegin();
        _ = try widgets.label(s, "RIPTIDE");
        _ = s.rowEnd();
    }
    _ = try s.spacer(s.em(1, 1));

    const arena = s.buildArena();
    const indices = try frame.key_map.indicesOf(arena, ui.commands.Lister.open_palette);
    const binding = if (indices.len != 0) try frame.key_map.entries.items[indices[0]].binding.string(arena) else "";
    {
        _ = try s.pushTag(".");
        defer _ = s.popTag();
        _ = try s.push(.text_alignment, .center);
        defer _ = s.pop(.text_alignment);
        _ = try s.rowBegin();
        _ = try s.spacer(.pct(1, 0));
        _ = try s.push(.pref_width, .childrenSum(1));
        _ = try s.push(.flags, flag.draw_border);
        try s.pushCornerRadius(fs * 0.5);
        const sig = try widgets.button(s, "###open_palette");
        s.popCornerRadius();
        _ = s.pop(.flags);
        _ = s.pop(.pref_width);
        {
            _ = try s.push(.parent, sig.box);
            defer _ = s.pop(.parent);
            _ = try s.push(.pref_width, .textDim(fs * 2, 1));
            defer _ = s.pop(.pref_width);
            _ = try widgets.label(s, "Search for commands");
            if (binding.len != 0) {
                _ = try s.pushTag("weak");
                defer _ = s.popTag();
                _ = try widgets.label(s, try arena.print("({s})", .{binding}));
            }
        }
        if (sig.clicked()) {
            try frame.panel_frame.pushRun(ui.commands.Lister.open_palette);
            s.ctxMenuClose();
            frame.panel_frame.menu_bar.leave();
        }
        _ = try s.spacer(.pct(1, 0));
        _ = s.rowEnd();
    }
    _ = try s.spacer(s.em(1, 1));
}
