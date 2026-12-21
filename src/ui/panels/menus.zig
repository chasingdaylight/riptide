//! Menus of commands: a list of buttons, the menu a tab opens when it is
//! right-clicked (the reference's Tab menu), and the menu of views the
//! add button opens.
//!
//! After `rd_cmd_list_menu_buttons` and `rd_cmd_spec_button`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference opens a tab's settings on a right click, and a lister of
//! commands from the add button.

const std = @import("std");
const commands = @import("commands.zig");
const core = @import("../core/__root__.zig");
const widgets = @import("../widgets/__root__.zig");
const Frame = @import("Frame.zig");
const Panel = @import("Panel.zig");

const State = core.State;
const flag = core.box_flag;

const tab_menu_key = "###tab_menu";
const add_menu_key = "###add_tab_menu";

/// A menu's buttons, an empty title a divider; returns the index of the
/// one clicked, closing the menu.
pub fn buttons(ui: *State, titles: []const []const u8) core.Error!?usize {
    var chosen: ?usize = null;
    for (titles, 0..) |title, i| {
        if (title.len == 0) {
            _ = try ui.pushTag("floating");
            defer _ = ui.popTag();
            try widgets.divider(ui, ui.em(1, 1));
            continue;
        }
        _ = try ui.setNext(.child_layout_axis, .x);
        const box = try ui.buildBoxFromPrint(flag.draw_border | flag.draw_background | flag.draw_hot_effects |
            flag.draw_active_effects | flag.clickable, "###cmd_{s}", .{title});
        _ = try ui.push(.parent, box);
        _ = try ui.push(.pref_height, .pct(1, 0));
        _ = try ui.spacer(ui.em(1, 1));
        _ = try ui.setNext(.pref_width, .textDim(10, 1));
        _ = try widgets.label(ui, title);
        _ = ui.pop(.pref_height);
        _ = ui.pop(.parent);
        if (ui.signalFromBox(box).clicked()) {
            chosen = i;
            ui.ctxMenuClose();
        }
    }
    return chosen;
}

/// `specs`' buttons, for the focused panel; returns the command of the
/// one clicked, if it applies.
pub fn specButtons(frame: *Frame, ui: *State, specs: []const commands.Spec) core.Error!?commands.Command {
    const titles = try ui.buildArena().alloc([]const u8, specs.len);
    for (specs, titles) |s, *t| t.* = s.title;
    const i = try buttons(ui, titles) orelse return null;
    return specs[i].make(frame.tree);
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
        if (try specButtons(frame, ui, &(commands.tab_specs ++ .{commands.divider} ++ commands.panel_specs))) |c| try frame.push(c);
    }
    try ui.endCtxMenu();
}

/// The menu of views: one opens in a new tab of the panel.
pub fn addTabMenu(frame: *Frame, ui: *State) core.Error!void {
    if (try ui.beginCtxMenu(.fromString(.zero, add_menu_key))) {
        _ = try ui.push(.pref_width, ui.em(30, 1));
        _ = try ui.pushTag("implicit");
        defer {
            _ = ui.popTag();
            _ = ui.pop(.pref_width);
        }
        const arena = ui.buildArena();
        const titles = try arena.alloc([]const u8, frame.rules.len);
        for (frame.rules, titles) |r, *t| t.* = r.title;
        if (try buttons(ui, titles)) |i| try frame.push(.{ .open_tab = .{ .panel = frame.add_menu_panel, .view = frame.rules[i].name } });
    }
    try ui.endCtxMenu();
}
