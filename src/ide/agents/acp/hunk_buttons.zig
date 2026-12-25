//! Accept Hunk and Reject Hunk on a hunk's heading in the Agent view
//! (#525), as the tab of a proposed edit has them (`proposal_view.zig`).

const std = @import("std");
const rstd = @import("rstd");
const Agents = @import("Agents.zig");
const Connection = @import("Connection.zig");
const hunks = @import("hunks.zig");
const parts = @import("view_parts.zig");
const ui = @import("../../../ui/__root__.zig");

const core = ui.core;
const widgets = ui.widgets;
const Action = parts.Action;
const Line = @import("../../../project/__root__.zig").git.diff.Line;
const button = parts.button;
const types = rstd.acp.types;

/// Which hunk the heading at line `at` begins.
pub fn hunkOf(lines: []const Line, at: usize) usize {
    var n: usize = 0;
    for (lines[0..at]) |l| n += @intFromBool(l.kind == .hunk);
    return n;
}

/// Accept Hunk and Reject Hunk at the end of a hunk's heading, or which was
/// chosen (#525).
pub fn build(s: *core.State, tt: *Agents.Tab, c: *const Connection, t: *const rstd.acp.Session.Tool, hunk: hunks.Hunk, d: types.Diff, i: usize) core.Error!?Action {
    const asked = c.session.askedAbout(t.id);
    const list = try tt.diffs.choices(t.id, hunk.content, d, if (asked) |a| a.id else null);
    const chosen = if (hunk.index < list.len) list[hunk.index] else return null;
    if (chosen == .open and !hunks.offered(asked orelse return null)) return null;
    _ = try s.spacer(.pct(1, 0));
    if (chosen != .open) {
        _ = try s.setNext(.pref_width, .textDim(1, 1));
        _ = try s.setNextTag(if (chosen == .accepted) "good" else "bad");
        _ = try widgets.label(s, if (chosen == .accepted) "Accepted" else "Rejected");
        return null;
    }
    const arena = s.buildArena();
    var out: ?Action = null;
    if (try button(s, "Accept Hunk", "agent_hunk_accept", tt.tab, i)) out = .{ .decide = .{ .tool = try arena.dupe(u8, t.id), .hunk = hunk, .what = .accepted } };
    if (try button(s, "Reject Hunk", "agent_hunk_reject", tt.tab, i)) out = .{ .decide = .{ .tool = try arena.dupe(u8, t.id), .hunk = hunk, .what = .rejected } };
    return out;
}
