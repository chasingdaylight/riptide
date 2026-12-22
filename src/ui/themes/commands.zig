//! The commands of a user's theme: one per preset, listed in the palette;
//! `set_theme`, which names a theme file; `edit_user_theme` and
//! `edit_project_theme`, which open the user's or the project's theme; and
//! those that edit its colors and save them as a theme file.
//!
//! After `RD_CmdKind_EditUserTheme`, `EditProjectTheme`, `AddThemeColor`, `ForkTheme`,
//! `SaveTheme` and `SaveAndSetTheme` (`src/raddbg/raddbg.mdesk`, and their
//! cases in `rd_frame`, `src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference lists its themes in a settings view; a preset's command sets
//! the `theme` that view would.

const std = @import("std");
const presets = @import("presets.zig");
const Queue = @import("../commands/Queue.zig");
const Settings = @import("Settings.zig");
const Spec = @import("../commands/Spec.zig");

pub const edit_user_theme = "edit_user_theme";
pub const edit_project_theme = "edit_project_theme";
pub const set_theme = "set_theme";
pub const add_theme_color = "add_theme_color";
pub const fork_theme = "fork_theme";
pub const save_theme = "save_theme";
pub const save_and_set_theme = "save_and_set_theme";

/// The filter tag of the presets' commands, and of the theme files' rows.
pub const themes = "themes";

/// What a command did, or asks of the program.
pub const Outcome = union(enum) {
    not_theme,
    /// The user's settings are to be shown.
    edit,
    /// The project's theme is to be shown.
    edit_project,
    /// The settings changed.
    set,
    /// The user's colors are to be saved as the theme file `name` (empty:
    /// none was given), and that theme set when `and_set`.
    save: struct { name: []const u8, and_set: bool },
};

/// A preset's command is named after its code name.
const set_prefix = "set_theme_";

const preset_specs = specs: {
    var out: [presets.table.len]Spec = undefined;
    for (presets.table, &out) |p, *s| s.* = .{
        .name = set_prefix ++ p.code_name,
        .display_name = "Theme: " ++ p.display_name,
        .description = "Sets the user's theme to " ++ p.display_name ++ ".",
        .search_tags = "theme,colors",
        .filter_tags = "{" ++ themes ++ "}",
    };
    break :specs out;
};

pub const specs = [_]Spec{
    .{ .name = edit_user_theme, .display_name = "Edit User Theme", .description = "Edits the current user's theme.", .search_tags = "theme,colors" },
    .{ .name = edit_project_theme, .display_name = "Edit Project Theme", .description = "Edits the current project's theme.", .search_tags = "theme,colors" },
    .{ .name = add_theme_color, .display_name = "Add Theme Color", .description = "Adds a new theme color." },
    .{ .name = fork_theme, .display_name = "Fork Theme", .description = "Imports all colors from the current theme so they can be individually edited." },
    .{ .name = save_theme, .display_name = "Save Theme", .description = "Saves all theme colors to a new theme file." },
    .{ .name = save_and_set_theme, .display_name = "Save And Set Theme", .description = "Saves all theme colors to a new theme file, and then sets that theme as the selected theme." },
    .{ .name = set_theme, .display_name = "Set Theme", .description = "Sets the user's theme to a theme file.", .list_in_ui = false },
} ++ preset_specs;

/// Runs `cmd` if it is a theme's, on `settings`; `file` is the text of the
/// theme file the settings name, if any.
pub fn run(settings: *Settings, cmd: Queue.Cmd, file: ?[]const u8) std.mem.Allocator.Error!Outcome {
    const name = cmd.name;
    if (std.mem.eql(u8, name, edit_user_theme)) return .edit;
    if (std.mem.eql(u8, name, edit_project_theme)) return .edit_project;
    if (std.mem.eql(u8, name, add_theme_color)) {
        try settings.addNewColor(file);
        return .set;
    }
    if (std.mem.eql(u8, name, fork_theme)) {
        try settings.fork(file);
        return .set;
    }
    if (std.mem.eql(u8, name, save_theme)) return .{ .save = .{ .name = cmd.regs.string, .and_set = false } };
    if (std.mem.eql(u8, name, save_and_set_theme)) return .{ .save = .{ .name = cmd.regs.string, .and_set = true } };
    if (std.mem.eql(u8, name, set_theme)) {
        if (cmd.regs.string.len == 0) return .not_theme;
        try settings.setTheme(cmd.regs.string);
        return .set;
    }
    if (!std.mem.startsWith(u8, name, set_prefix)) return .not_theme;
    const code_name = name[set_prefix.len..];
    for (&presets.table) |*p| if (std.mem.eql(u8, p.code_name, code_name)) {
        try settings.setTheme(p.display_name);
        return .set;
    };
    return .not_theme;
}
