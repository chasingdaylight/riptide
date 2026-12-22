//! Menus of commands: a list of buttons, each a command that runs when it
//! is clicked; and the menu a tab opens when it is right-clicked (the
//! reference's Tab menu).
//!
//! After `rd_cmd_list_menu_buttons` and `rd_cmd_spec_button`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference opens a tab's settings on a right click.

const std = @import("std");
const cmds = @import("../commands/__root__.zig");
const commands = @import("commands.zig");
const core = @import("../core/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const Frame = @import("Frame.zig");
const View = @import("View.zig");

const State = core.State;
const flag = core.box_flag;

const tab_menu_key = "###tab_menu";

/// A command's button: its display name, from `frame`'s table, or else a
/// view's title or the name (`rd_cmd_spec_button`).
pub fn cmdButton(frame: *const Frame, ui: *State, name: []const u8) core.Error!core.Signal {
    const title = if (cmds.Spec.fromName(frame.specs, name)) |s|
        s.display_name
    else if (View.ruleFromName(frame.rules, name)) |r| r.title else name;
    _ = try ui.setNext(.child_layout_axis, .x);
    const box = try ui.buildBoxFromPrint(flag.draw_border | flag.draw_background | flag.draw_hot_effects |
        flag.draw_active_effects | flag.clickable, "###cmd_{s}", .{name});
    _ = try ui.push(.parent, box);
    _ = try ui.push(.pref_height, .pct(1, 0));
    _ = try ui.spacer(ui.em(1, 1));
    _ = try ui.setNext(.pref_width, .textDim(10, 1));
    _ = try widgets.label(ui, title);
    _ = ui.pop(.pref_height);
    _ = ui.pop(.parent);
    return ui.signalFromBox(box);
}

/// The buttons of the commands `names`, an empty name a divider; the one
/// clicked is queued to run for the focused panel and its selected tab,
/// and the menu closes (`rd_cmd_list_menu_buttons`).
pub fn cmdListButtons(frame: *Frame, ui: *State, names: []const []const u8) core.Error!void {
    for (names) |name| {
        if (name.len == 0) {
            _ = try ui.pushTag("floating");
            defer _ = ui.popTag();
            try widgets.divider(ui, ui.em(1, 1));
            continue;
        }
        if ((try cmdButton(frame, ui, name)).clicked()) {
            try frame.pushRun(name);
            ui.ctxMenuClose();
        }
    }
}

/// Opens the tab menu under the mouse; its commands are for the focused
/// panel and its selected tab.
pub fn openTabMenu(ui: *State, anchor: *core.Box) void {
    ui.ctxMenuOpen(.fromString(.zero, tab_menu_key), anchor.key, ui.mouse.sub(anchor.rect.min));
}

/// The tab menu: the reference's Tab menu, then its Panel menu.
pub fn tabMenu(frame: *Frame, ui: *State) core.Error!void {
    if (try ui.beginCtxMenu(.fromString(.zero, tab_menu_key))) {
        _ = try ui.push(.pref_width, ui.em(50, 1));
        _ = try ui.pushTag("implicit");
        defer {
            _ = ui.popTag();
            _ = ui.pop(.pref_width);
        }
        try cmdListButtons(frame, ui, &(commands.tab_menu ++ .{""} ++ commands.panel_menu));
    }
    try ui.endCtxMenu();
}
