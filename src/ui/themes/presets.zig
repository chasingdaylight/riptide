//! The RAD Debugger's themes, each a file of its `theme_color`s
//! (`presets/`), by the names it shows and keeps in a user's `theme`.
//!
//! After `RD_ThemePresetTable` (`src/raddbg/raddbg.mdesk`), its
//! `rd_theme_preset_display_string_table` and `rd_theme_preset_cfg_string_table`,
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");

/// A theme of the table.
pub const Preset = struct {
    /// `name_lower`
    code_name: []const u8,
    /// `display_string`, which a user's `theme` names.
    display_name: []const u8,
    /// `cfg`: a `theme` of `theme_color`s, as metadesk text.
    cfg: []const u8,
};

/// The table, in its order.
pub const table = [_]Preset{
    .{ .code_name = "default_dark", .display_name = "Default (Dark)", .cfg = @embedFile("presets/default_dark.mdesk") },
    .{ .code_name = "default_light", .display_name = "Default (Light)", .cfg = @embedFile("presets/default_light.mdesk") },
    .{ .code_name = "vs_dark", .display_name = "VS (Dark)", .cfg = @embedFile("presets/vs_dark.mdesk") },
    .{ .code_name = "vs_light", .display_name = "VS (Light)", .cfg = @embedFile("presets/vs_light.mdesk") },
    .{ .code_name = "solarized_dark", .display_name = "Solarized (Dark)", .cfg = @embedFile("presets/solarized_dark.mdesk") },
    .{ .code_name = "solarized_light", .display_name = "Solarized (Light)", .cfg = @embedFile("presets/solarized_light.mdesk") },
    .{ .code_name = "handmade_hero", .display_name = "Handmade Hero", .cfg = @embedFile("presets/handmade_hero.mdesk") },
    .{ .code_name = "naysayer", .display_name = "Naysayer", .cfg = @embedFile("presets/naysayer.mdesk") },
    .{ .code_name = "four_coder", .display_name = "4coder", .cfg = @embedFile("presets/four_coder.mdesk") },
    .{ .code_name = "grove", .display_name = "Grove", .cfg = @embedFile("presets/grove.mdesk") },
    .{ .code_name = "far_manager", .display_name = "Far Manager", .cfg = @embedFile("presets/far_manager.mdesk") },
};

/// The theme a user has when theirs names none (`RD_ThemePreset_DefaultDark`).
pub const default = &table[0];

/// The preset shown as `name`, if any (the preset half of
/// `rd_theme_tree_from_name`).
pub fn fromDisplayName(name: []const u8) ?*const Preset {
    for (&table) |*p| if (std.mem.eql(u8, p.display_name, name)) return p;
    return null;
}
