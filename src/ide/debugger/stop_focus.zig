//! Going to the line a debuggee stopped at. Where the source opens is the
//! reference's rule (`find_code_location`), and it takes the focus; but a
//! terminal or an agent's tab that has the focus keeps it, so that what is
//! being typed there still goes there, and the source's tab pulses until
//! the user goes to it (emanspeaks, #740).

const std = @import("std");
const agent_view = @import("../agents/acp/view.zig");
const problems = @import("../problems.zig");
const terminal_view = @import("../terminal_view.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;

/// Whether a tab of the view `view` keeps the focus when a stop comes.
pub fn keepsFocus(view: []const u8) bool {
    for ([_][]const u8{ terminal_view.name, terminal_view.command_name, agent_view.name }) |v| {
        if (std.mem.eql(u8, view, v)) return true;
    }
    return false;
}

/// Shows `location`, `PATH:LINE:COL`. In the panel of the tab that keeps
/// the focus the source's tab opens behind it; in another it is selected.
pub fn goTo(fr: *Frame, arena: Allocator, location: []const u8) Allocator.Error!void {
    const panel = fr.tree.focused;
    const tab = panel.selected_tab;
    const keeps = if (tab) |t| keepsFocus(t.view) else false;
    if (!keeps) return fr.queue.push("find_code_location", .{ .string = location });
    try problems.findCodeLocation(fr, location, arena);
    const source = fr.tree.focused.selected_tab;
    // the next file goes where this one did, as if it had had the focus
    fr.last_text_panel = fr.tree.focused.id;
    fr.tree.focusTab(panel, tab);
    fr.tree.focusPanel(panel);
    if (source) |s| if (s != tab) fr.panel_frame.attention.call(s.id);
}
