//! A text tab's settings, which its gear button shows: its font size and
//! whether its lines are numbered.
//!
//! After the `tab` and `text` schemas (`font_size`, "Tab Font Size", from
//! 6 to 72; `show_line_numbers`; `src/raddbg/raddbg.mdesk`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools;
//! without its language, wrapping and scrolling settings.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const text_view = @import("text_view.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;

pub const settings: ui.panels.View.Settings = .{ .rows = 2, .build = build };

/// The settings' own state, in the tab's.
pub const State = struct {
    line_numbers: bool = true,
    buf: [16]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
};

fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx) orelse return;
    const tab = try ctx.state(text_view.TabState);
    const st = &tab.settings;
    st.edit.buffer = &st.buf;
    const row_h = @floor(s.top(.font_size) * ui.panels.View.settings_row_ems);

    _ = try s.setNext(.focus_hot, .on);
    _ = try s.setNext(.focus_active, .on);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const nav = try s.buildBoxFromString(flag.default_focus_nav_y, "###text_settings");
    _ = try s.push(.parent, nav);
    defer _ = s.pop(.parent);
    _ = try s.push(.pref_height, .px(row_h, 1));
    defer _ = s.pop(.pref_height);

    {
        try rowBegin(s, "Tab Font Size");
        defer _ = s.rowEnd();
        const size = if (tab.font_size == 0) fr.font_size else tab.font_size;
        _ = try s.setNext(.pref_width, .pct(1, 0));
        const sig = try widgets.lineEdit(s, &st.edit, try s.buildArena().print("{d}", .{size}), "###tab_font_size");
        if (sig.committed()) {
            const typed = std.mem.trim(u8, st.edit.text(), " \t");
            if (std.fmt.parseInt(u32, typed, 10)) |n| {
                tab.font_size = std.math.clamp(@as(f32, @floatFromInt(n)), 6, 72);
            } else |_| fr.setStatus("A font size is a whole number of points, from 6 to 72.");
        }
        if (sig.box.has(flag.clip)) fr.text_edit_mode = true;
    }
    {
        try rowBegin(s, "Show Line Numbers");
        defer _ = s.rowEnd();
        const sig = try widgets.toggleSwitch(s, st.line_numbers, "###show_line_numbers");
        if (sig.pressed()) st.line_numbers = !st.line_numbers;
    }
}

/// A row, with the setting's name left of its value.
fn rowBegin(s: *core.State, name: []const u8) core.Error!void {
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    _ = try s.spacer(s.em(0.5, 1));
    _ = try s.setNext(.pref_width, s.em(14, 1));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, name);
}
