//! The settings among the palette's rows, each its display name and its
//! value, choosing it showing where it is set: the focused tab's and the
//! window's, then the user's and the project's, in the order of the RAD
//! Debugger's `open_palette` (`query:config.$tab`, `query:config.$window`,
//! `query:user_settings`, `query:project_settings`; `rd_frame`,
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools), which edits them in its rows.

const std = @import("std");
const text_settings = @import("text_settings.zig");
const text_view = @import("text_view.zig");
const unusual_setting = @import("unusual_setting.zig");
const whitespace = @import("whitespace.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const Settings = @import("../project/Settings.zig");

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const themes = ui.themes;

fn onOff(b: bool) []const u8 {
    return if (b) "On" else "Off";
}

fn orDefault(s: []const u8) []const u8 {
    return if (s.len == 0) "Default" else s;
}

/// The focused tab's settings, which open its settings, and the window's.
pub fn tabAndWindow(fr: *Frame, arena: Allocator, out: *std.ArrayList(Item)) Allocator.Error!void {
    if (fr.tree.focused.selected_tab) |tab| {
        const size = if (ui.panels.View.fontSize(tab)) |s| try arena.print("{d}", .{s}) else "Default";
        try out.append(arena, .{ .name = "Tab Font Size", .detail = size, .command = "tab_settings" });
        if (std.mem.eql(u8, tab.view, text_view.name)) {
            try out.append(arena, .{ .name = "Show Line Numbers", .detail = onOff(text_settings.lineNumbers(tab)), .command = "tab_settings" });
            try out.appendSlice(arena, &.{
                .{ .name = "Mark Unusual Characters", .detail = onOff(text_settings.markUnusual(tab)), .command = "tab_settings" },
                .{ .name = "Line Wrapping", .detail = onOff(text_settings.lineWrapping(tab)), .command = "tab_settings" },
                .{ .name = "Tab Indentation", .detail = text_settings.indentation(tab), .command = "tab_settings" },
                .{ .name = "Tab Trim Trailing Whitespace", .detail = onOff(try whitespace.trims(fr, tab)), .command = "tab_settings" },
            });
        }
    }
    try out.append(arena, .{ .name = "Use Project Theme", .detail = onOff(fr.theme_settings.use_project_theme orelse true), .command = themes.commands.edit_user_theme });
}

/// The user's settings, which open User Settings, and the project's, which
/// open its theme or its settings file.
pub fn userAndProject(fr: *Frame, arena: Allocator, out: *std.ArrayList(Item)) Allocator.Error!void {
    const user = themes.commands.edit_user_theme;
    const ts = &fr.theme_settings;
    const theme = if (ts.theme.len != 0) ts.theme else if (ts.colors.items.len == 0) themes.presets.default.display_name else "None";
    const fonts = &fr.font_settings;
    const alternative = fonts.use_alternative_font_for_ui orelse true;
    try out.appendSlice(arena, &.{
        .{ .name = "User Theme", .detail = theme, .command = user },
        .{ .name = "Use Alternative Font For UI", .detail = onOff(alternative), .command = user },
        .{ .name = "Which Unusual Characters", .detail = unusual_setting.label(fr.unusual_marking), .command = user },
    });
    if (alternative) {
        try out.appendSlice(arena, &.{
            .{ .name = "UI Font", .detail = orDefault(fonts.main_font), .command = user },
            .{ .name = "Code Font", .detail = orDefault(fonts.code_font), .command = user },
        });
    } else try out.append(arena, .{ .name = "Font", .detail = orDefault(fonts.font), .command = user });

    const io = fr.io orelse return;
    const p = try fr.projects.get(io);
    const s = &p.settings;
    const file = "project_settings";
    try out.appendSlice(arena, &.{
        .{ .name = "Project Theme", .detail = if (s.theme.theme.len != 0) s.theme.theme else "None", .command = themes.commands.edit_project_theme },
        .{ .name = "Form Language", .detail = @tagName(s.form_language), .command = file },
        .{ .name = "Zig", .detail = orDefault(s.zig), .command = file },
        .{ .name = "Build Step", .detail = orDefault(s.buildStep()), .command = file },
        .{ .name = "Run Step", .detail = s.runStep(), .command = file },
        .{ .name = "Build Configuration", .detail = if (s.current()) |c| c.name else "None", .command = "select_configuration" },
        .{ .name = "Zig Language Server", .detail = if (s.zig_server.len == 0) "None" else s.zig_server, .command = file },
        .{ .name = "C Language Server", .detail = if (s.c_server.len == 0) "None" else s.c_server, .command = file },
        .{ .name = "Project Indentation", .detail = Settings.indentName(s.indentation), .command = file },
        .{ .name = "Tab Width", .detail = try arena.print("{d}", .{s.tab_width}), .command = file },
        .{ .name = "Project Trim Trailing Whitespace", .detail = onOff(s.trim_trailing_whitespace), .command = file },
        .{ .name = "Format On Save", .detail = onOff(s.format_on_save), .command = file },
    });
}
