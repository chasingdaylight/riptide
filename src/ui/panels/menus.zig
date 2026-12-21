//! Menus of commands: a list of buttons, each a command that runs when it
//! is clicked; the menu a tab opens when it is right-clicked (the
//! reference's Tab menu); and the menu of views the add button opens.
//!
//! After `rd_cmd_list_menu_buttons` and `rd_cmd_spec_button`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference opens a tab's settings on a right click, and a lister of
//! commands from the add button.

const std = @import("std");
const cmds = @import("../commands/__root__.zig");
const commands = @import("commands.zig");
const core = @import("../core/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");
const View = @import("View.zig");

const State = core.State;
const flag = core.box_flag;

const tab_menu_key = "###tab_menu";
const add_menu_key = "###add_tab_menu";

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

/// Opens the menu of views below the add button of panel `panel`.
pub fn openAddTabMenu(frame: *Frame, ui: *State, anchor: *core.Box, panel: Panel.Id) void {
    frame.add_menu_panel = panel;
    ui.ctxMenuOpen(.fromString(.zero, add_menu_key), anchor.key, .{ .x = 0, .y = anchor.rect.size().y });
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

/// The menu of views: each view's command, which opens it in a new tab of
/// the panel.
pub fn addTabMenu(frame: *Frame, ui: *State) core.Error!void {
    if (try ui.beginCtxMenu(.fromString(.zero, add_menu_key))) {
        _ = try ui.push(.pref_width, ui.em(30, 1));
        _ = try ui.pushTag("implicit");
        defer {
            _ = ui.popTag();
            _ = ui.pop(.pref_width);
        }
        for (frame.rules) |r| if ((try cmdButton(frame, ui, r.name)).clicked()) {
            try frame.queue.push(cmds.run_command.name, .{ .cmd_name = r.name, .panel = frame.add_menu_panel });
            ui.ctxMenuClose();
        };
    }
    try ui.endCtxMenu();
}
