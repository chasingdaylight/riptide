//! The Agent view's heading (#467): the agent's name, version and state,
//! the tokens in its context and what the session cost (#538), with Cancel while a turn runs, Restart and Show Log.

const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../../ui/__root__.zig");
const Connection = @import("Connection.zig");
const parts = @import("view_parts.zig");

const core = ui.core;
const Outcome = parts.Outcome;
const TabState = parts.TabState;
const button = parts.button;
const fill = parts.fill;

/// The usage after the state: `, 53k of 200k tokens, 0.05 USD`.
pub fn usage(arena: std.mem.Allocator, u: ?rstd.acp.updates.Usage) std.mem.Allocator.Error![]const u8 {
    const x = u orelse return "";
    const tokens = try arena.print(", {s} of {s} tokens", .{ try short(arena, x.used), try short(arena, x.size) });
    const cost = x.cost orelse return tokens;
    return arena.print("{s}, {d:.2} {s}", .{ tokens, cost.amount, cost.currency });
}

fn short(arena: std.mem.Allocator, n: u64) std.mem.Allocator.Error![]const u8 {
    return if (n < 1000) arena.print("{d}", .{n}) else arena.print("{d}k", .{n / 1000 + @intFromBool(n % 1000 >= 500)});
}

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
            .failed => |why| try arena.print("could not start: {s}", .{why}),
        } else "ended",
    };
    try fill(s, try arena.print("{s} {s}, {s}{s}", .{ who, c.agent.agent_version, state, try usage(arena, c.session.usage) }));
    if (c.session.running and !c.session.canceling and c.state == .ready) {
        if (try button(s, "Cancel", "agent_cancel", tab, 0)) out.action = .cancel;
    }
    if (try button(s, "Restart", "agent_restart", tab, 0)) out.action = .restart;
    if (try button(s, if (st.show_log) "Hide Log" else "Show Log", "agent_log", tab, 0)) out.action = .toggle_log;
    return out;
}
