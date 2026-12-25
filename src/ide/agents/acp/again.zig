//! An Agent tab's last session, taken up again (#536; "Loading Sessions"
//! and "Resuming Sessions" of the Agent Client Protocol, schema 1.39.1):
//! the tab keeps the session's ID, title and folder among its settings,
//! which the layout file saves, and a tab without a running agent offers
//! it beside a new one, in that folder's project only, as the protocol has
//! a session belong to its folder. The conversation itself is the agent's
//! to keep: `session/load` replays it, `session/resume` does not.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const Connection = @import("Connection.zig");

const Allocator = std.mem.Allocator;
const Tab = ui.panels.Tab;

pub const session_setting = "session";
pub const title_setting = "session_title";
pub const folder_setting = "session_folder";

/// Keeps the session of `c` in its tab's settings; none where the agent
/// cannot take one up.
pub fn remember(fr: *Frame, tab: *Tab, c: *const Connection) Allocator.Error!void {
    if (c.state != .ready) return;
    const can = c.agent.load_session or c.agent.resume_session;
    try set(fr, tab, session_setting, if (can) c.session.id else "");
    try set(fr, tab, title_setting, if (can) c.session.title else "");
    try set(fr, tab, folder_setting, if (can) c.cwd else "");
}

fn set(fr: *Frame, tab: *Tab, name: []const u8, value: []const u8) Allocator.Error!void {
    if (std.mem.eql(u8, tab.setting(name) orelse "", value)) return;
    try fr.tree.setTabSetting(tab, name, value);
}

/// A session a tab may take up: its ID, and its title where it had one;
/// `none` for a new one.
pub const Last = struct {
    id: []const u8,
    title: []const u8 = "",

    pub const none: Last = .{ .id = "" };
};

/// The last session of `tab`, where the project's folder is still its.
pub fn last(fr: *const Frame, tab: *const Tab) ?Last {
    const id = tab.setting(session_setting) orelse return null;
    const root = if (fr.projects.current) |*p| p.root else return null;
    if (!std.ascii.eqlIgnoreCase(root, tab.setting(folder_setting) orelse return null)) return null;
    return .{ .id = id, .title = tab.setting(title_setting) orelse "" };
}

test {
    _ = @import("_test/again.zig");
}
