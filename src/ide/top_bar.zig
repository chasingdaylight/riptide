//! The window's top bar: the menu names, each opening its menu below it.
//! Alt focuses the bar (`ui.commands.MenuBar`), which underlines each
//! name's letter: the letter, or Alt with it, opens the menu, the arrows
//! go from one menu to the next, and in a menu an item's letter runs it.
//!
//! After the top bar of `rd_window_frame` ("build top bar", its menus and
//! their buttons; `src/raddbg/raddbg_core.c`) and `rd_menu_bar_button`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Its menus
//! hold the commands of `commands.zig`, `view_menu.zig`, `design_commands.zig`,
//! `build_commands.zig` and `debugger/commands.zig`, with the reference's
//! letters for the commands it has.

const std = @import("std");
const build_commands = @import("build_commands.zig");
const code_commands = @import("code_commands.zig");
const commands = @import("commands.zig");
const debugger_commands = @import("debugger/commands.zig");
const design_commands = @import("design_commands.zig");
const help_menu = @import("help_menu.zig");
const ui = @import("../ui/__root__.zig");
const view_menu = @import("view_menu.zig");
const Frame = @import("Frame.zig");

const Bounds = core.Bounds;
const Key = core.Key;
const PointF32 = core.PointF32;
const State = core.State;
const core = ui.core;
const flag = core.box_flag;
const panels = ui.panels;
const widgets = ui.widgets;
const wm = core.wm;

/// A menu of commands, or one built by `custom`, with the letter that
/// opens it and its key.
const Menu = struct {
    name: []const u8,
    codepoint: u21,
    key: wm.Key,
    items: []const []const u8 = &.{},
    codepoints: []const u21 = &.{},
    submenus: []const panels.menus.Submenu = &.{},
    custom: ?*const fn (*Frame, *State) core.Error!void = null,
};

pub const menus = [_]Menu{
    .{ .name = "File", .codepoint = 'f', .key = .f, .items = &commands.file_menu, .codepoints = &commands.file_menu_codepoints },
    .{ .name = "Edit", .codepoint = 'e', .key = .e, .items = &design_commands.edit_menu, .codepoints = &design_commands.edit_menu_codepoints },
    .{ .name = "Window", .codepoint = 'w', .key = .w, .items = &commands.window_menu, .codepoints = &commands.window_menu_codepoints },
    .{ .name = "Panel", .codepoint = 'p', .key = .p, .items = &panels.commands.panel_menu, .codepoints = &panels.commands.panel_menu_codepoints },
    .{ .name = "View", .codepoint = 'v', .key = .v, .items = &view_menu.menu, .codepoints = &view_menu.codepoints, .submenus = &view_menu.submenus },
    .{ .name = "Code", .codepoint = 'c', .key = .c, .items = &code_commands.menu, .codepoints = &code_commands.menu_codepoints },
    .{ .name = "Build", .codepoint = 'b', .key = .b, .items = &build_commands.menu, .codepoints = &build_commands.menu_codepoints },
    .{ .name = "Debug", .codepoint = 'd', .key = .d, .items = &debugger_commands.menu, .codepoints = &debugger_commands.menu_codepoints },
    .{ .name = "Format", .codepoint = 'o', .key = .o, .items = &design_commands.format_menu, .codepoints = &design_commands.format_menu_codepoints },
    .{ .name = "Help", .codepoint = 'h', .key = .h, .custom = help_menu.build },
};

comptime {
    for (menus) |m| {
        std.debug.assert(m.custom != null or m.items.len == m.codepoints.len);
        for (m.submenus) |sub| std.debug.assert(sub.items.len == sub.codepoints.len);
    }
}

/// Builds the bar in `rect`, and the menu that is open.
pub fn build(fr: *Frame, s: *State, rect: Bounds) core.Error!void {
    const fs = s.top(.font_size);
    const bar = &fr.panel_frame.menu_bar;
    const window_focused = s.input.window_focused;
    const any_open = s.anyCtxMenuIsOpen();
    const bar_focus: core.FocusKind = if (bar.focused and window_focused and !any_open) .on else .none;
    _ = try s.push(.focus_hot, bar_focus);
    _ = try s.push(.focus_active, bar_focus);
    _ = try s.setNext(.flags, flag.default_focus_nav | flag.disable_focus_overlay | flag.draw_drop_shadow);
    _ = try s.pushTag("menu_bar");
    const pane = try widgets.paneBegin(s, rect, "###top_bar");
    pane.corner_radii = @splat(0);
    _ = try s.push(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    _ = s.pop(.pref_width);
    _ = s.pop(.focus_active);
    _ = s.pop(.focus_hot);
    _ = try s.push(.focus_hot, .none);
    _ = try s.push(.focus_active, .none);
    {
        _ = try s.spacer(s.em(0.5, 1));
        _ = try s.setNext(.flags, flag.draw_background);
        _ = try s.setNext(.pref_width, .childrenSum(1));
        _ = try s.rowBegin();
        _ = try s.push(.pref_width, .textDim(20, 1));
        _ = try s.pushTag("implicit");
        _ = try s.push(.visual_margin_x, fs * 0.45);
        _ = try s.push(.visual_margin_y, fs * 0.5);
        try s.pushCornerRadius(fs * 0.5);
        var open: ?usize = null;
        for (menus, 0..) |m, i| if (s.ctxMenuIsOpen(menuKey(m))) {
            open = i;
        };
        // the arrows go from one open menu to the next while the bar is focused
        var next: usize = open orelse 0;
        if (open != null and bar.focused and window_focused) {
            var it: ?*core.EventNode = null;
            while (s.nextEvent(it)) |n| {
                it = n;
                const dx = n.v.delta_2s32.x;
                if (dx == 0) continue;
                next = if (dx > 0) (next + 1) % menus.len else (next + menus.len - 1) % menus.len;
                s.eatEvent(n);
            }
        }
        for (menus, 0..) |m, i| {
            const key = menuKey(m);
            _ = try s.setNext(.fastpath_codepoint, m.codepoint);
            const alt_key = s.keyPress(wm.modifier.alt, m.key);
            if (bar.showsLetters(any_open)) _ = try s.setNext(.flags, flag.draw_text_fastpath_codepoint);
            if (!s.ctxMenuIsOpen(key)) _ = try s.setNextTag("weak");
            const box = try s.buildBoxFromString(flag.draw_text | flag.draw_border | flag.draw_background | flag.clickable | flag.draw_hot_effects, m.name);
            const sig = s.signalFromBox(box);
            const below: PointF32 = .{ .x = 0, .y = box.rect.max.y - box.rect.min.y };
            if (open) |o| {
                const moved = next == i and i != o;
                if ((sig.hovering() and !s.ctxMenuIsOpen(key)) or moved) s.ctxMenuOpen(key, box.key, below);
            } else if (sig.pressed() or alt_key) {
                if (s.ctxMenuIsOpen(key)) s.ctxMenuClose() else s.ctxMenuOpen(key, box.key, below);
            }
        }
        s.popCornerRadius();
        _ = s.pop(.visual_margin_y);
        _ = s.pop(.visual_margin_x);
        _ = s.popTag();
        _ = s.pop(.pref_width);
        _ = s.rowEnd();
    }
    _ = s.pop(.focus_active);
    _ = s.pop(.focus_hot);
    _ = s.rowEnd();
    _ = widgets.paneEnd(s);
    _ = s.popTag();
    for (menus) |m| {
        const is_open = try s.beginCtxMenu(menuKey(m));
        if (is_open) {
            _ = try s.push(.pref_width, s.em(50, 1));
            _ = try s.pushTag("implicit");
            if (m.custom) |build_menu| try build_menu(fr, s) else try panels.menus.cmdListButtons(&fr.panel_frame, s, m.items, m.codepoints, m.submenus);
            _ = s.popTag();
            _ = s.pop(.pref_width);
        }
        try s.endCtxMenu();
        if (is_open) try panels.menus.submenu(&fr.panel_frame, s, m.submenus);
    }
}

fn menuKey(m: Menu) Key {
    return .fromString(.zero, m.name);
}
