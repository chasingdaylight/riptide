//! An ACP agent's terminal logins (#540; "Terminal authentication" of the
//! Agent Client Protocol, schema 1.39.1): the agent's own program started
//! again with the method's arguments and variables in a terminal tab, all
//! of it shown and asked about first; an exit code of 0 is a login, after
//! which the agent is started again, and anything else is not one.

const std = @import("std");
const Frame = @import("../../Frame.zig");
const launch = @import("../launch.zig");
const Agents = @import("Agents.zig");
const Connection = @import("Connection.zig");
const terminals = @import("terminals.zig");
const Pty = @import("../../terminal/Pty.zig");

const Allocator = std.mem.Allocator;

/// Whether logins in a terminal are offered to the agent `program` is: not
/// to a batch file, which reads its arguments a second time.
pub fn offered(program: []const u8) bool {
    return !std.ascii.endsWithIgnoreCase(program, ".cmd") and !std.ascii.endsWithIgnoreCase(program, ".bat");
}

/// The user chose the terminal method `method`: asked about at the next
/// poll, or its tab shown where it runs.
pub fn begin(fr: *Frame, c: *Connection, method: usize) void {
    if (c.term_login) |l| {
        if (fr.tree.tabFromId(l.tab)) |t| {
            fr.tree.focusTab(t.panel, t);
            fr.tree.focusPanel(t.panel);
        }
        return;
    }
    c.term_login = .{ .serial = c.next_serial, .method = method };
    c.next_serial += 1;
}

/// The command line of the method `method`: the agent's words, then its.
pub fn commandLine(arena: Allocator, argv: []const []const u8, args: []const []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for ([_][]const []const u8{ argv, args }) |list| for (list) |a| {
        if (out.items.len != 0) try out.append(arena, ' ');
        const plain = a.len != 0 and std.mem.findAny(u8, a, " \t\r\n\"") == null;
        try out.appendSlice(arena, if (plain) a else try launch.quoteArg(arena, a));
    };
    return out.items;
}

pub const Step = enum { none, changed, started_again };

/// Goes on with the login of `c`, the agent of the Agent tab `agent_tab`;
/// `c` is gone once the agent was started again.
pub fn poll(fr: *Frame, agents: *Agents, c: *Connection, agent_tab: u64, arena: Allocator) Allocator.Error!Step {
    const l = c.term_login orelse return .none;
    if (l.tab == 0) {
        // logged in some other way, or gone, before the answer
        if (c.state != .logging_in) {
            c.term_login = null;
            return .changed;
        }
        return ask(fr, agents, c, l, agent_tab, arena);
    }
    const s = fr.terminals.of(l.tab) orelse return failed(c, "The login did not end: its tab was closed.");
    const code = s.exit orelse return .none;
    if (code != 0) return failed(c, try arena.print("The login failed: it ended with code {d}.", .{code}));
    const tab = fr.tree.tabFromId(agent_tab) orelse return .none;
    fr.tree.focusTab(tab.panel, tab);
    fr.tree.focusPanel(tab.panel);
    try agents.start(fr, agent_tab, tab.expr, .{ .id = c.again, .title = c.again_title });
    return .started_again;
}

fn failed(c: *Connection, why: []const u8) Allocator.Error!Step {
    c.term_login = null;
    try c.setNotice(why);
    return .changed;
}

fn ask(fr: *Frame, agents: *Agents, c: *Connection, l: Connection.TermLogin, agent_tab: u64, arena: Allocator) Allocator.Error!Step {
    const m = c.agent.auth_methods[l.method];
    const line = try commandLine(arena, c.argv, m.args);
    var about: std.ArrayList(u8) = .empty;
    try about.print(arena, "{s}\nin {s}", .{ try terminals.plain(arena, line), try terminals.plain(arena, c.cwd) });
    for (m.env, 0..) |v, i| try about.print(arena, "{s}{s}={s}", .{ if (i == 0) "\nwith " else ", ", try terminals.plain(arena, v.name), try terminals.plain(arena, v.value) });
    if (about.items.len > terminals.max_question) return failed(c, "The login's command is too long for RIPTIDE to show.");
    const yes = try agents.question.confirm(agents.gpa, l.serial, "Log in to the agent in a terminal?", about.items) orelse return .none;
    if (!yes) {
        c.term_login = null;
        return .changed;
    }
    const env = try arena.alloc(Pty.Var, m.env.len);
    for (m.env, env) |v, *e| e.* = .{ .name = v.name, .value = v.value };
    const t = try terminals.openTab(fr, agent_tab);
    const s = try fr.terminals.open(t.id, terminals.start_size, .{ .command = line, .cwd = c.cwd, .env = env, .rerun = false });
    if (s.failed) {
        fr.tree.closeTab(t);
        return failed(c, "The login's command could not be started.");
    }
    c.term_login = .{ .serial = l.serial, .method = l.method, .tab = t.id };
    try c.setNotice("");
    // the user answers it there
    fr.tree.focusTab(t.panel, t);
    fr.tree.focusPanel(t.panel);
    return .changed;
}

test {
    _ = @import("_test/logins.zig");
}
