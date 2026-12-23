//! The Agent view's heading (#467): the agent's name, version and state,
//! with Cancel while a turn runs, Restart and Show Log.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const Connection = @import("Connection.zig");
const parts = @import("view_parts.zig");

const core = ui.core;
const Outcome = parts.Outcome;
const TabState = parts.TabState;
const button = parts.button;
const fill = parts.fill;

pub fn heading(s: *core.State, conn: ?*Connection, st: *TabState, tab: u64) core.Error!Outcome {
    const arena = s.buildArena();
    var out: Outcome = .{};
    const c = conn orelse {
        _ = try s.setNextTag("weak");
        try fill(s, "No agent runs in this tab.");
        return out;
    };
    const who = if (c.agent.title.len != 0) c.agent.title else if (c.agent.name.len != 0) c.agent.name else "The agent";
    const state: []const u8 = switch (c.state) {
        .starting => "starting",
        .logging_in => "wants a login",
        .ready => if (c.session.running) "working" else "ready",
        .ended => if (c.end) |e| switch (e) {
            .exited => |code| try arena.print("ended with exit code {d}", .{code}),
            .killed => "ended",
            .stopped => "stopped",
            .failed => |err| try arena.print("could not start: {t}", .{err}),
        } else "ended",
    };
    try fill(s, try arena.print("{s} {s}, {s}", .{ who, c.agent.agent_version, state }));
    if (c.session.running and !c.session.canceling and c.state == .ready) {
        if (try button(s, "Cancel", "agent_cancel", tab, 0)) out.action = .cancel;
    }
    if (try button(s, "Restart", "agent_restart", tab, 0)) out.action = .restart;
    if (try button(s, if (st.show_log) "Hide Log" else "Show Log", "agent_log", tab, 0)) out.action = .toggle_log;
    return out;
}
