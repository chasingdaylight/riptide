//! The Agent tabs and their agents of the Agent Client Protocol (#467):
//! which agents there are (`Profiles.zig`), each tab's connection, started
//! in the project's folder with RIPTIDE's MCP server, polled each frame,
//! and closed with its tab; and RIPTIDE's question about a file an agent
//! asks to read or write (`files.zig`) or a command it asks to run
//! (`terminals.zig`), one at a time.

const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../../Frame.zig");
const Question = @import("../Question.zig");
const Connection = @import("Connection.zig");
const Diffs = @import("Diffs.zig");
const Profiles = @import("Profiles.zig");
const files = @import("files.zig");
const markdown = @import("markdown.zig");
const again = @import("again.zig");
const attachments = @import("attachments.zig");
const logins = @import("logins.zig");
const sessions = @import("sessions.zig");
const terminals = @import("terminals.zig");
const split = @import("../../../project/CompileCommands.zig").split;

const Allocator = std.mem.Allocator;
const types = rstd.acp.types;
const Agents = @This();

pub const view_name = "agent";
pub const Last = again.Last;

/// An Agent tab's agent; `conn` null before it starts and after it could
/// not.
pub const Tab = struct {
    tab: u64,
    conn: ?*Connection = null,
    /// Why it could not start; in `gpa`.
    failed: []u8 = "",
    /// The diffs its view shows.
    diffs: Diffs,
    /// The lines of its messages' Markdown (#524).
    texts: markdown.Cache,
    /// What its next prompt carries besides its text (#539).
    attachments: attachments.List,
};

gpa: Allocator,
profiles: Profiles,
tabs: std.ArrayList(Tab) = .empty,
question: Question = .{},
/// Each connection's questions are numbered from its own base.
next_base: u64 = 1,
/// The Agent tab that last had the focus, by ID, which the commands act on.
last_tab: u64 = 0,
/// The option whose choices the lister shows, by its ID (`options.zig`);
/// in `gpa`.
choosing: []u8 = "",
/// The agent asked for its sessions while the lister shows them (`sessions.zig`).
asking_sessions: sessions.Asking = .{},

pub fn init(gpa: Allocator) Agents {
    return .{ .gpa = gpa, .profiles = .init(gpa) };
}

pub fn deinit(self: *Agents) void {
    for (self.tabs.items) |*t| {
        self.freeTab(null, t);
        t.diffs.deinit();
        t.texts.deinit();
        t.attachments.deinit();
    }
    self.asking_sessions.end(self.gpa);
    self.tabs.deinit(self.gpa);
    self.profiles.deinit();
    self.question.deinit(self.gpa);
    self.gpa.free(self.choosing);
}

/// The lister is to show the choices of the option `id`.
pub fn choose(self: *Agents, id: []const u8) Allocator.Error!void {
    const copy = try self.gpa.dupe(u8, id);
    self.gpa.free(self.choosing);
    self.choosing = copy;
}

/// Ends the agent of `t` and, in `fr`, its commands; without one, they
/// end with the terminals.
fn freeTab(self: *Agents, fr: ?*Frame, t: *Tab) void {
    if (t.conn) |c| {
        if (fr) |f| terminals.releaseAll(f, c);
        c.finish();
    }
    t.conn = null;
    self.gpa.free(t.failed);
    t.failed = "";
    t.diffs.deinit();
    t.diffs = .init(self.gpa);
    t.texts.deinit();
    t.texts = .init(self.gpa);
    t.attachments.dropNotes();
}

/// Forgets the agents, whose processes another interface has now (#787).
pub fn letGo(self: *Agents) void {
    for (self.tabs.items) |*t| {
        if (t.conn) |c| c.letGo();
        t.conn = null;
    }
}

/// The agent of the Agent tab `tab`, if one runs or ran there.
pub fn of(self: *const Agents, tab: u64) ?*Tab {
    for (self.tabs.items) |*t| if (t.tab == tab) return t;
    return null;
}

/// The agent of the Agent tab `tab`, made if there is none yet.
pub fn entry(self: *Agents, tab: u64) Allocator.Error!*Tab {
    if (self.of(tab)) |t| return t;
    try self.tabs.append(self.gpa, .{ .tab = tab, .diffs = .init(self.gpa), .texts = .init(self.gpa), .attachments = .init(self.gpa) });
    return &self.tabs.items[self.tabs.items.len - 1];
}

/// The connection of the Agent tab `tab`.
pub fn connection(self: *const Agents, tab: u64) ?*Connection {
    const t = self.of(tab) orelse return null;
    return t.conn;
}

/// Starts the agent `name` in the Agent tab `tab`, ending the one there,
/// with the session `session` taken up, or a new one for none.
pub fn start(self: *Agents, fr: *Frame, tab: u64, name: []const u8, session: Last) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // the caller's may be the ending agent's
    const name_now = try arena.dupe(u8, name);
    const wanted: Last = .{ .id = try arena.dupe(u8, session.id), .title = try arena.dupe(u8, session.title) };
    const t = try self.entry(tab);
    self.freeTab(fr, t);
    switch (try self.connect(fr, arena, name_now, .session)) {
        .conn => |c| {
            t.conn = c;
            c.again = try self.gpa.dupe(u8, wanted.id);
            c.again_title = try self.gpa.dupe(u8, wanted.title);
        },
        .why => |w| t.failed = try self.gpa.dupe(u8, w),
    }
}

/// An agent started, or why it could not be.
pub const Connected = union(enum) { conn: *Connection, why: []const u8 };

/// Starts the agent `name` in the project's folder, for a session there or
/// for the list of its sessions alone.
pub fn connect(self: *Agents, fr: *Frame, arena: Allocator, name: []const u8, use: enum { session, list }) Allocator.Error!Connected {
    const io = fr.io orelse return .{ .why = "RIPTIDE cannot start programs here." };
    const p = self.profiles.find(name) orelse return .{ .why = try arena.print("No agent is named {s}.", .{name}) };
    const root = if (fr.projects.current) |*pr| pr.root else return .{ .why = "Open a project first: the agent works in the project's folder." };
    const argv = try split(arena, p.command);
    if (argv.len == 0) return .{ .why = try arena.print("The agent {s} has no command line.", .{name}) };
    var servers: std.ArrayList(types.McpServer) = .empty;
    if (use == .session) try self.prepare(fr, io, arena, root, &servers);
    const c = Connection.start(self.gpa, io, argv, root, servers.items, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .why = try arena.print("{s} could not be started: {t}", .{ argv[0], err }) },
    };
    c.next_serial = self.next_base << 32;
    self.next_base += 1;
    return .{ .conn = c };
}

/// Before a session in `root`: the files as they are before the first agent
/// of this folder, and RIPTIDE's MCP server for it, into `servers`.
fn prepare(_: *Agents, fr: *Frame, io: std.Io, arena: Allocator, root: []const u8, servers: *std.ArrayList(types.McpServer)) Allocator.Error!void {
    const ch = &fr.agent_changes;
    if (!ch.started or !std.mem.eql(u8, ch.root, root)) try ch.begin(io, root);
    if (!try fr.mcp.ensure(fr.io) or fr.mcp.exe.len == 0) return;
    const vars = try fr.mcp.env(arena);
    const env = try arena.alloc(types.EnvVariable, vars.len);
    for (vars, env) |v, *e| e.* = .{ .name = v.name, .value = v.value };
    try servers.append(arena, .{ .name = "riptide", .command = fr.mcp.exe, .args = &.{"mcp"}, .env = env });
}

/// Handles what each agent sent and answers its files; ends those whose
/// tab was closed. Whether anything changed.
pub fn poll(self: *Agents, fr: *Frame, arena: Allocator) Allocator.Error!bool {
    var changed = false;
    var i: usize = 0;
    while (i < self.tabs.items.len) {
        const t = &self.tabs.items[i];
        if (fr.tree.tabFromId(t.tab) == null) {
            self.freeTab(fr, t);
            t.diffs.deinit();
            t.texts.deinit();
            t.attachments.deinit();
            _ = self.tabs.swapRemove(i);
            changed = true;
            continue;
        }
        i += 1;
        const c = t.conn orelse continue;
        const before = c.session.asked.items.len;
        if (try c.poll()) changed = true;
        if (fr.tree.tabFromId(t.tab)) |at| try again.remember(fr, at, c);
        // a permission asked is said where the tab may not be seen
        if (c.session.asked.items.len > before) fr.setStatus("An agent asks for permission in its Agent tab");
        if (try files.answer(fr, self, c, arena)) changed = true;
        if (try terminals.answer(fr, self, c, t.tab, arena)) changed = true;
        // last, as it may start the agent again
        if (try logins.poll(fr, self, c, t.tab, arena) != .none) changed = true;
    }
    if (try sessions.poll(fr, &self.asking_sessions)) changed = true;
    // a question about a request no longer waiting is withdrawn
    if (self.question.about()) |n| if (!self.waiting(n)) self.question.clear(self.gpa);
    return changed;
}

fn waiting(self: *const Agents, serial: u64) bool {
    for (self.tabs.items) |t| if (t.conn) |c| {
        for (c.files.items) |f| if (f.serial == serial) return true;
        for (c.term_asks.items) |x| if (x.serial == serial) return true;
        if (c.term_login) |l| if (l.serial == serial) return true;
    };
    return false;
}

/// The question the popup shows, while it is not answered.
pub fn asked(self: *const Agents) ?*const Question.Asked {
    return self.question.shown();
}

/// The user's answer to the question shown.
pub fn answerAsked(self: *Agents, choice: Question.Choice) void {
    self.question.pick(choice);
}

/// Whether a permission request waits in any tab.
pub fn asking(self: *const Agents) bool {
    for (self.tabs.items) |t| if (t.conn) |c| if (c.session.asked.items.len != 0) return true;
    return false;
}

test {
    _ = @import("_test/Agents.zig");
}
