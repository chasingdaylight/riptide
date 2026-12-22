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
/// view's title or the name, and its bindings at the right when `frame`
/// has them (`rd_cmd_spec_button`). The bindings take their own clicks.
/// One not `status.enabled` is drawn disabled; `check_slot` leaves room
/// at the left for the mark of a checked one, as the reference does for
/// its icon.
pub fn cmdButton(frame: *const Frame, ui: *State, name: []const u8, status: cmds.Availability.Status, check_slot: bool) core.Error!core.Signal {
    const title = if (cmds.Spec.fromName(frame.specs, name)) |s|
        s.display_name
    else if (View.ruleFromName(frame.rules, name)) |r| r.title else name;
    // as the reference's frame wraps a button that cannot run
    if (!status.enabled) _ = try ui.pushTag("weak");
    defer if (!status.enabled) {
        _ = ui.popTag();
    };
    _ = try ui.setNext(.child_layout_axis, .x);
    const disabled: core.BoxFlags = if (status.enabled) 0 else flag.disabled;
    const box = try ui.buildBoxFromPrint(flag.draw_border | flag.draw_background | flag.draw_hot_effects |
        flag.draw_active_effects | flag.clickable | disabled, "###cmd_{s}", .{name});
    _ = try ui.push(.parent, box);
    _ = try ui.push(.pref_height, .pct(1, 0));
    _ = try ui.spacer(ui.em(1, 1));
    if (check_slot) {
        _ = try ui.setNext(.pref_width, ui.em(2, 1));
        _ = try ui.setNext(.text_alignment, .center);
        _ = try widgets.label(ui, if (status.checked orelse false) cmds.Availability.check_mark else "");
    }
    {
        _ = try ui.push(.pref_width, .textDim(10, 1));
        defer _ = ui.pop(.pref_width);
        // the letter that picks it, underlined
        _ = try ui.setNext(.flags, flag.draw_text_fastpath_codepoint);
        _ = try ui.setNext(.fastpath_codepoint, box.fastpath_codepoint);
        _ = try widgets.label(ui, title);
        _ = try ui.spacer(.pct(1, 0));
        if (frame.bindings) |ctx| {
            _ = try ui.setNext(.flags, flag.clickable);
            _ = try ui.setNext(.group_key, .zero);
            _ = try ui.push(.pref_width, .childrenSum(1));
            _ = try ui.push(.font_size, ui.top(.font_size) * 0.95);
            _ = try ui.pushTag("weak");
            _ = try ui.push(.fastpath_codepoint, null);
            defer {
                _ = ui.pop(.fastpath_codepoint);
                _ = ui.popTag();
                _ = ui.pop(.font_size);
                _ = ui.pop(.pref_width);
            }
            _ = try ui.namedRowBegin("###bindings");
            try cmds.binding_buttons.bindingButtons(ui, ctx, name, "", std.math.maxInt(usize), .{ .add_new = true });
            _ = ui.namedRowEnd();
        }
    }
    _ = try ui.spacer(ui.em(1, 1));
    _ = ui.pop(.pref_height);
    _ = ui.pop(.parent);
    return ui.signalFromBox(box);
}

/// The buttons of the commands `names`, an empty name a divider; the one
/// clicked is queued to run for the focused panel and its selected tab,
/// and the menu closes (`rd_cmd_list_menu_buttons`); one that cannot run
/// is not. When one of them can be checked, each has room for the mark.
/// `codepoints`, empty or one per name, are the letters that pick them (0 for
/// none); choosing one leaves the menu bar.
pub fn cmdListButtons(frame: *Frame, ui: *State, names: []const []const u8, codepoints: []const u21) core.Error!void {
    var check_slot = false;
    for (names) |name| {
        if (name.len != 0 and cmds.Availability.of(frame.availability, name).checked != null) check_slot = true;
    }
    for (names, 0..) |name, i| {
        if (name.len == 0) {
            _ = try ui.pushTag("floating");
            defer _ = ui.popTag();
            try widgets.divider(ui, ui.em(1, 1));
            continue;
        }
        const status = cmds.Availability.of(frame.availability, name);
        if (i < codepoints.len and codepoints[i] != 0) _ = try ui.setNext(.fastpath_codepoint, codepoints[i]);
        if ((try cmdButton(frame, ui, name, status, check_slot)).clicked() and status.enabled) {
            try frame.pushRun(name);
            ui.ctxMenuClose();
            frame.menu_bar.leave();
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
        // the Tab menu's letters alone, as the Panel menu's would repeat them
        try cmdListButtons(frame, ui, &(commands.tab_menu ++ .{""} ++ commands.panel_menu), &commands.tab_menu_codepoints);
    }
    try ui.endCtxMenu();
}
