//! What a program says of a command before a menu or a lister shows it:
//! whether it can run now, and whether what it turns on is on. One that
//! cannot run is shown as the reference's window frame shows such a
//! button, with `UI_BoxFlag_Disabled` and the "weak" tag (`rd_window_frame`,
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools), and is not run from there.

const icons = @import("../icons/__root__.zig");

const Availability = @This();

/// The icon of a command that is on, in the place of its own icon.
pub const check_icon: icons.Kind = .check;

pub const Status = struct {
    enabled: bool = true,
    /// Whether it is on, for a command that turns something on and off;
    /// null for another.
    checked: ?bool = null,
};

ctx: *anyopaque,
func: *const fn (ctx: *anyopaque, name: []const u8) Status,

/// The status of the command `name`; enabled and not checkable without an
/// availability.
pub fn of(self: ?Availability, name: []const u8) Status {
    const a = self orelse return .{};
    return a.func(a.ctx, name);
}
