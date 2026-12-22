//! The commands that choose a user's theme: one per preset, listed in the
//! palette, and `edit_user_theme`, which lists them alone.
//!
//! After `RD_CmdKind_EditUserTheme` (`src/raddbg/raddbg.mdesk`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! The reference lists its themes in a settings view, which this has not;
//! a preset's command sets the `theme` that view would.

const std = @import("std");
const presets = @import("presets.zig");
const Lister = @import("../commands/Lister.zig");
const Queue = @import("../commands/Queue.zig");
const Settings = @import("Settings.zig");
const Spec = @import("../commands/Spec.zig");

pub const edit_user_theme = "edit_user_theme";

/// The filter tag of the presets' commands.
pub const themes = "themes";

/// What a command did.
pub const Outcome = enum { not_theme, listed, set };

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
} ++ preset_specs;

/// Runs `cmd` if it is a theme's: `edit_user_theme` opens `lister` on
/// the presets, and a preset's names it the theme of `settings`.
pub fn run(settings: *Settings, lister: *Lister, cmd: Queue.Cmd) std.mem.Allocator.Error!Outcome {
    if (std.mem.eql(u8, cmd.name, edit_user_theme)) {
        lister.openWith(themes, false, cmd.regs.ui_key);
        return .listed;
    }
    if (!std.mem.startsWith(u8, cmd.name, set_prefix)) return .not_theme;
    const code_name = cmd.name[set_prefix.len..];
    for (&presets.table) |*p| if (std.mem.eql(u8, p.code_name, code_name)) {
        try settings.setTheme(p.display_name);
        return .set;
    };
    return .not_theme;
}
