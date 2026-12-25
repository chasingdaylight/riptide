//! Themes: the RAD Debugger's presets, a user's theme as config text, and
//! the commands that choose one.

pub const commands = @import("commands.zig");
pub const patterns = @import("patterns.zig");
pub const presets = @import("presets.zig");
pub const Settings = @import("Settings.zig");

test {
    _ = @import("_test/patterns.zig");
    _ = @import("_test/settings.zig");
}
