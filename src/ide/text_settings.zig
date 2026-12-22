//! A text tab's own settings, after the tab's font size: whether its lines
//! are numbered, whether unusual characters are marked (#279), whether
//! long lines wrap (#285), its indentation, and whether saving trims its
//! lines' ends (#282), kept with the tab in the layout.
//!
//! After the `text` schema (`show_line_numbers`, default 1; `line_wrapping`,
//! there default 1 and here 0;
//! `src/raddbg/raddbg.mdesk`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; without its language and scrolling
//! settings.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const whitespace = @import("whitespace.zig");
const Frame = @import("Frame.zig");
const Settings = @import("../project/Settings.zig");

const core = ui.core;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;

pub const settings: ui.panels.View.Settings = .{ .rows = 5, .build = build };

/// The tab's setting of whether its lines are numbered.
pub const line_numbers_setting = "show_line_numbers";

/// Whether `tab`'s lines are numbered: yes unless its setting is 0.
pub fn lineNumbers(tab: *const Tab) bool {
    const v = tab.setting(line_numbers_setting) orelse return true;
    return !(v.len == 1 and v[0] == '0');
}

/// The tab's setting of whether characters outside plain ASCII, and
/// invisible ones, are marked (#279).
pub const unusual_setting = "mark_unusual_characters";

/// Whether `tab` marks unusual characters: yes unless its setting is 0.
pub fn markUnusual(tab: *const Tab) bool {
    const v = tab.setting(unusual_setting) orelse return true;
    return !std.mem.eql(u8, v, "0");
}

/// The tab's setting of whether long lines wrap at the view's width (#285).
pub const wrap_setting = "line_wrapping";

/// Whether `tab`'s long lines wrap: no unless its setting is 1.
pub fn lineWrapping(tab: *const Tab) bool {
    const v = tab.setting(wrap_setting) orelse return false;
    return std.mem.eql(u8, v, "1");
}

/// The indentation choices of the tab, as its setting writes them, and
/// their buttons.
const indent_choices = [_][]const u8{ "auto", "tabs", "2", "3", "4", "8" };
const indent_labels = [_][]const u8{ "Auto", "Tabs", "2", "3", "4", "8" };

/// The tab's indentation setting: one of `indent_choices`.
pub fn indentation(tab: *const Tab) []const u8 {
    const v = tab.setting(whitespace.indentation_setting) orelse return "auto";
    return Settings.indentName(Settings.parseIndent(v));
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    {
        try ui.panels.TabSettings.rowBegin(s, "Show Line Numbers");
        defer _ = s.rowEnd();
        const on = lineNumbers(ctx.tab);
        const sig = try widgets.toggleSwitch(s, on, "###show_line_numbers");
        if (sig.pressed()) try ctx.setSetting(line_numbers_setting, if (on) "0" else "1");
    }
    {
        try ui.panels.TabSettings.rowBegin(s, "Unusual Characters");
        defer _ = s.rowEnd();
        const on = markUnusual(ctx.tab);
        const sig = try widgets.toggleSwitch(s, on, "###mark_unusual_characters");
        if (sig.pressed()) try ctx.setSetting(unusual_setting, if (on) "0" else "1");
    }
    {
        try ui.panels.TabSettings.rowBegin(s, "Line Wrapping");
        defer _ = s.rowEnd();
        const on = lineWrapping(ctx.tab);
        const sig = try widgets.toggleSwitch(s, on, "###line_wrapping");
        if (sig.pressed()) try ctx.setSetting(wrap_setting, if (on) "0" else "1");
    }
    {
        try ui.panels.TabSettings.rowBegin(s, "Indentation");
        defer _ = s.rowEnd();
        _ = try s.push(.pref_width, s.em(4, 1));
        defer _ = s.pop(.pref_width);
        const now = indentation(ctx.tab);
        for (indent_choices, indent_labels) |choice, label| {
            if (std.mem.eql(u8, choice, now)) _ = try s.setNextTag("pop");
            const sig = try widgets.button(s, try s.buildArena().print("{s}###indentation_{s}", .{ label, choice }));
            if (sig.clicked()) try ctx.setSetting(whitespace.indentation_setting, choice);
        }
    }
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    try ui.panels.TabSettings.rowBegin(s, "Trim Whitespace");
    defer _ = s.rowEnd();
    const on = try whitespace.trims(fr, ctx.tab);
    const sig = try widgets.toggleSwitch(s, on, "###trim_trailing_whitespace");
    if (sig.pressed()) try ctx.setSetting(whitespace.trim_setting, if (on) "0" else "1");
}
