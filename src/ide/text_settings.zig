//! A text tab's own settings, after the tab's font size: whether its lines
//! are numbered, kept with the tab in the layout.
//!
//! After the `text` schema (`show_line_numbers`, default 1;
//! `src/raddbg/raddbg.mdesk`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; without its language, wrapping and
//! scrolling settings.

const ui = @import("../ui/__root__.zig");

const core = ui.core;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;

pub const settings: ui.panels.View.Settings = .{ .rows = 1, .build = build };

/// The tab's setting of whether its lines are numbered.
pub const line_numbers_setting = "show_line_numbers";

/// Whether `tab`'s lines are numbered: yes unless its setting is 0.
pub fn lineNumbers(tab: *const Tab) bool {
    const v = tab.setting(line_numbers_setting) orelse return true;
    return !(v.len == 1 and v[0] == '0');
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    try ui.panels.TabSettings.rowBegin(s, "Show Line Numbers");
    defer _ = s.rowEnd();
    const on = lineNumbers(ctx.tab);
    const sig = try widgets.toggleSwitch(s, on, "###show_line_numbers");
    if (sig.pressed()) try ctx.setSetting(line_numbers_setting, if (on) "0" else "1");
}
