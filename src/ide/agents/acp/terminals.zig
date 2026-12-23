//! The commands an ACP agent runs in RIPTIDE's terminals (#534; the
//! protocol's "Terminals"): `terminal/create` asked in RIPTIDE's popup each
//! time, since the client checks the commands it runs itself, unless the
//! user allowed them for the session or always (#554), then handed as one
//! line to a shell (`shell.zig`) on a pseudo terminal, in a tab of its own
//! (view `agent_command`) beside the Output view, which keeps showing its
//! output after the agent releases it and never starts it again;
//! `terminal/output` the text of its screen and the lines kept above it,
//! `wait_for_exit` answered once it ends, `kill` and `release` ending it.

const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../../Frame.zig");
const Agents = @import("Agents.zig");
const Connection = @import("Connection.zig");
const files = @import("files.zig");
const rows = @import("rows.zig");
const shell = @import("shell.zig");
const Pty = @import("../../terminal/Pty.zig");
const Terminals = @import("../../terminal/Terminals.zig");
const view_tabs = @import("../../view_tabs.zig");
const ui = @import("../../../ui/__root__.zig");

const Allocator = std.mem.Allocator;
const Client = rstd.acp.Client;
const types = rstd.acp.types;
const vt = rstd.vt;
const path = std.Io.Dir.path;

pub const view_name = @import("../../terminal_view.zig").command_name;

/// The screen a command starts on, until its tab is shown at its size.
pub const start_size: Pty.Size = .{ .columns = 120, .rows = 30 };

/// The most lines of a command's output the Agent view shows.
pub const shown_lines = 12;

/// The most of a question's text, so that all of a command is seen.
pub const max_question = 2000;

/// Answers the `terminal/*` requests of `c`, the agent of the Agent tab
/// `agent_tab`, that can be answered now: a `create` asked holds up the
/// creates after it, and a `wait_for_exit` waits for its command. Whether
/// any was answered.
pub fn answer(fr: *Frame, agents: *Agents, c: *Connection, agent_tab: u64, arena: Allocator) Allocator.Error!bool {
    var any = false;
    var held = false;
    var i: usize = 0;
    while (i < c.term_asks.items.len) {
        const ask = c.term_asks.items[i];
        const body = switch (ask.what) {
            .create => |cr| if (held) null else try create(fr, agents, c, agent_tab, ask, cr, arena),
            .terminal => |t| try request(fr, agents.gpa, c, ask.id, t.id, t.asked, arena),
        };
        if (body) |b| {
            try c.answerTerm(i, b);
            any = true;
        } else {
            if (ask.what == .create) held = true;
            i += 1;
        }
    }
    return any;
}

fn create(fr: *Frame, agents: *Agents, c: *Connection, agent_tab: u64, ask: Connection.TermAsk, cr: Connection.Create, arena: Allocator) Allocator.Error!?[]u8 {
    const gpa = agents.gpa;
    // no question once the agent ended or its turn is being canceled
    if (c.state == .ended or c.session.canceling) return try Client.answerError(gpa, ask.id, Client.request_cancelled, "The turn was canceled.");
    const cwd = cr.cwd orelse c.cwd;
    if (!path.isAbsolute(cwd)) return try Client.answerError(gpa, ask.id, Client.invalid_params, "The folder is not absolute.");
    const sh = try shell.of(arena, &fr.terminals.profiles);
    const line = try shell.line(arena, sh, cr.command, cr.args);
    if (!allowed(fr, c)) {
        const about = try detail(arena, line, sh.name, cwd, c.cwd, cr.env);
        if (about.len > max_question) return try Client.answerError(gpa, ask.id, files.refused, "The command is too long for RIPTIDE to show the user: put it in a script.");
        switch (try agents.question.choose(gpa, ask.serial, "Let the agent run this command?", about, "Allow for the Session") orelse return null) {
            .no => return try Client.answerError(gpa, ask.id, files.refused, "The user said No in RIPTIDE."),
            .yes => {},
            .more => c.commands_allowed = true,
        }
    }
    const run = try shell.run(arena, sh, line);
    var env: std.ArrayList(Pty.Var) = .empty;
    // the agent's own take the place of the shell's
    for (run.env) |v| if (!has(cr.env, v.name)) try env.append(arena, v);
    for (cr.env) |v| try env.append(arena, .{ .name = v.name, .value = v.value });
    const t = try openTab(fr, agent_tab);
    const s = try fr.terminals.open(t.id, start_size, .{ .command = run.command, .title = line, .cwd = cwd, .env = env.items, .rerun = false });
    if (s.failed) {
        fr.tree.closeTab(t);
        return try Client.answerError(gpa, ask.id, files.refused, "The command could not be started.");
    }
    const id = try c.addTerminal(t.id, cr.limit);
    fr.setStatus(try arena.print("The agent runs {s}", .{try plain(arena, line[0..@min(line.len, 60)])}));
    return try Client.answerTerminalCreated(gpa, ask.id, id);
}

fn has(env: []const types.EnvVariable, name: []const u8) bool {
    for (env) |v| if (std.ascii.eqlIgnoreCase(v.name, name)) return true;
    return false;
}

/// Whether the agent of `c` runs commands without being asked about: the
/// user allowed them in its session, or the user's or the project's
/// `agents_run_commands` does.
pub fn allowed(fr: *const Frame, c: *const Connection) bool {
    if (c.commands_allowed or fr.acp.profiles.allow_commands) return true;
    const p = if (fr.projects.current) |*p| p else return false;
    return p.settings.agents_run_commands;
}

fn request(fr: *Frame, gpa: Allocator, c: *Connection, id: rstd.lsp.jsonrpc.Id, term: []const u8, asked: Client.TerminalAsk, arena: Allocator) Allocator.Error!?[]u8 {
    const t = c.terminalOf(term) orelse return try Client.answerError(gpa, id, Client.resource_not_found, "No terminal has that ID.");
    const s = fr.terminals.of(t.tab);
    // a wait asked before the release is still answered
    if (t.released and asked != .wait_for_exit) return try Client.answerError(gpa, id, Client.resource_not_found, "The terminal was released.");
    switch (asked) {
        .output => {
            const o = try output(arena, s, t.limit);
            return try Client.answerTerminalOutput(gpa, id, o.text, o.truncated, exitOf(s));
        },
        .wait_for_exit => return try Client.answerTerminalExit(gpa, id, exitOf(s) orelse return null),
        .kill => {
            if (s) |x| x.kill();
            return try Client.answerDone(gpa, id);
        },
        .release => {
            if (s) |x| x.kill();
            t.released = true;
            return try Client.answerDone(gpa, id);
        },
    }
}

/// Ends the commands of `c` that run: its agent ended or starts again.
pub fn releaseAll(fr: *Frame, c: *Connection) void {
    for (c.terminals.items) |*t| {
        if (fr.terminals.of(t.tab)) |s| s.kill();
        t.released = true;
    }
}

/// `text` with what would not show or would show otherwise than it runs
/// (control characters, and those that hide or turn text around) written
/// as its code.
pub fn plain(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    const view = std.unicode.Utf8View.init(text) catch return "(not text)";
    var it = view.iterator();
    while (it.nextCodepointSlice()) |bytes| {
        const c = std.unicode.utf8Decode(bytes) catch unreachable;
        switch (c) {
            0...0x1f, 0x7f...0x9f, 0xad, 0x200b...0x200f, 0x2028...0x202e, 0x2060...0x206f, 0xfeff => try out.print(arena, "\\u{{{x}}}", .{c}),
            else => try out.appendSlice(arena, bytes),
        }
    }
    return out.items;
}

/// What the question says of a command: its line, the shell that reads it,
/// its folder, whether that is outside the project's, and the variables it
/// is given.
pub fn detail(arena: Allocator, line: []const u8, by: []const u8, cwd: []const u8, root: []const u8, env: []const types.EnvVariable) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(arena, "{s}\nby {s}\nin {s}", .{ try plain(arena, line), by, try plain(arena, cwd) });
    const trim = std.mem.trimEnd;
    const inside = std.ascii.eqlIgnoreCase(trim(u8, cwd, "\\/"), trim(u8, root, "\\/")) or files.within(root, cwd);
    if (!inside) try out.appendSlice(arena, ", outside the project's folder");
    for (env, 0..) |v, i| try out.print(arena, "{s}{s}={s}", .{ if (i == 0) "\nwith " else ", ", try plain(arena, v.name), try plain(arena, v.value) });
    return out.items;
}

/// A tab for a command beside the Output view, selected there unless that
/// is the Agent tab's panel; the keyboard stays where it is.
pub fn openTab(fr: *Frame, agent_tab: u64) Allocator.Error!*ui.panels.Tab {
    const home = if (fr.tree.tabFromId(agent_tab)) |t| t.panel else fr.tree.focused;
    const panel = view_tabs.outputPanel(fr) orelse home;
    if (panel == home) {
        const n = panel.tabs.items.len;
        return fr.tree.newTab(panel, if (n > 0) panel.tabs.items[n - 1] else null, view_name);
    }
    return fr.tree.openTab(panel, view_name);
}

/// How the command of `s` ended, once it has; ended with no code where
/// its tab was closed or it could not start.
pub fn exitOf(s: ?*const Terminals.Session) ?Client.Exit {
    const x = s orelse return .{};
    if (x.failed) return .{};
    const code = x.exit orelse return null;
    return .{ .code = code };
}

/// The text of the screen of `s` and the lines kept above it, at most
/// `limit` bytes of its end; truncated also where lines left the history.
pub fn output(arena: Allocator, s: ?*Terminals.Session, limit: ?u64) Allocator.Error!struct { text: []const u8, truncated: bool } {
    const x = s orelse return .{ .text = "", .truncated = false };
    const screen = &x.screen;
    x.hold();
    defer x.letGo();
    const all: vt.Selection = .{ .anchor = .{ .line = 0, .column = 0 }, .head = .{ .line = screen.lineCount() -| 1, .column = screen.columns -| 1 } };
    const text = std.mem.trimEnd(u8, try all.text(arena, screen), " \r\n");
    const kept = types.keepEnd(text, limit);
    const dropped = screen.history.total > screen.history.count;
    return .{ .text = kept.text, .truncated = kept.truncated or dropped };
}

/// The last `shown_lines` lines of the output of `s` that are not blank.
pub fn lastLines(arena: Allocator, s: *Terminals.Session) Allocator.Error![]const []const u8 {
    const screen = &s.screen;
    s.hold();
    defer s.letGo();
    const n = screen.lineCount();
    const from = n -| (shown_lines * 4);
    const sel: vt.Selection = .{ .anchor = .{ .line = from, .column = 0 }, .head = .{ .line = n -| 1, .column = screen.columns -| 1 } };
    const text = std.mem.trim(u8, try sel.text(arena, screen), " \r\n");
    if (text.len == 0) return &.{};
    var all: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |l| try all.append(arena, l);
    return all.items[all.items.len -| shown_lines..];
}

/// The commands of `c` as the Agent view's rows show them.
pub fn shown(arena: Allocator, fr: *const Frame, c: *const Connection) Allocator.Error![]const rows.Terminal {
    const out = try arena.alloc(rows.Terminal, c.terminals.items.len);
    for (c.terminals.items, out) |t, *o| {
        const s = fr.terminals.of(t.tab) orelse {
            o.* = .{ .id = t.id, .tab = 0, .command = "A command", .state = "its tab was closed", .lines = &.{} };
            continue;
        };
        const state = if (s.exit) |code| try arena.print("ended with code {d}", .{code}) else "running";
        o.* = .{ .id = t.id, .tab = t.tab, .command = try plain(arena, s.title), .state = state, .lines = try lastLines(arena, s) };
    }
    return out;
}

test {
    _ = @import("_test/terminals.zig");
}
