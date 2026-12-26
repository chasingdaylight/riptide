//! From one interface to its next code when that keeps its state in another
//! layout (#787): the old writes what it keeps, the new is made from it,
//! and only then does the old let go of what runs and end. Whatever fails
//! before that leaves the old one as it was.

const std = @import("std");
const line = @import("table.zig");
const win32 = @import("rstd").win32.everything;

pub const Over = union(enum) {
    /// The new interface, on the window; the old one is gone.
    done: *line.Handle,
    /// What the old one is in the middle of; it goes on, to be tried again.
    waits: []const u8,
    /// Which part the new code could not take; the old one goes on. Empty
    /// where memory ran out or a form could not be written.
    refused: []const u8,
};

/// `ui` is the interface of the table `old`, on the window `hwnd`; `start`
/// is what it was made from. `old` is to be the current table meanwhile,
/// as its windows end with messages.
pub fn over(old: *const line.Table, new: *const line.Table, start: *const line.Start, ui: *line.Handle, hwnd: win32.HWND) Over {
    var written: line.Written = .{};
    if (old.write(ui, &written) != .ok) return .{ .refused = "" };
    if (written.waits) |w| return .{ .waits = w };
    var from = start.*;
    from.before = &written.whole;
    var made: line.Made = .{};
    // its strings are the code's own, which stays
    if (new.make(&from, &made) != .ok) return .{ .refused = made.lost };
    const next = made.handle orelse return .{ .refused = made.lost };
    old.letGo(ui);
    old.windowGoing(ui);
    old.end(ui);
    // starts nothing, as it was given the engine, so it cannot fail
    _ = new.windowMade(next, hwnd);
    return .{ .done = next };
}
