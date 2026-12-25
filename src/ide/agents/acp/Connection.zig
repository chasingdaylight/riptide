//! One agent of the Agent Client Protocol, for an Agent tab (#467; "The
//! Agent Client Protocol, as the other path" in the design): its process,
//! started without a console as a language server is
//! (`project.Process`), and its protocol (`rstd.acp`): the start, a login
//! where the agent wants one, a session in the project's folder with
//! RIPTIDE's MCP server, the turns, the permission requests and the
//! cancel. The files the agent asks to read or write wait in `files`, and
//! its `terminal/*` requests in `term_asks`, for the window to answer
//! (`files.zig`, `terminals.zig`), which keeps its commands in `terminals`.
//! What the agent writes to its standard error is kept in `log`.

const std = @import("std");
const rstd = @import("rstd");
const logins = @import("logins.zig");
const sessions = @import("sessions.zig");
const Process = @import("../../../project/Process.zig");
const version = @import("build_options").version;

const Allocator = std.mem.Allocator;
const Io = std.Io;
const acp = rstd.acp;
const types = acp.types;
const Id = rstd.lsp.jsonrpc.Id;
const Connection = @This();

pub const State = enum { starting, logging_in, ready, ended };

/// A `terminal/*` request of the agent's; its strings in its arena.
pub const TermAsk = struct {
    arena: std.heap.ArenaAllocator,
    id: Id,
    /// Its number, which RIPTIDE's question about a create keeps.
    serial: u64,
    what: union(enum) {
        create: Create,
        terminal: struct { id: []const u8, asked: acp.Client.TerminalAsk },
    },
};

/// A command to run; `cwd` null for the session's folder.
pub const Create = struct {
    command: []const u8,
    args: []const []const u8,
    env: []const types.EnvVariable,
    cwd: ?[]const u8,
    limit: ?u64,
};

/// A terminal made for the agent: its ID, in `gpa`, and the tab that
/// shows it.
pub const Term = struct { id: []u8, tab: u64, limit: ?u64, released: bool = false };

/// A login being made in a terminal (`logins.zig`): the serial of its
/// question, the method's index, and the terminal's tab once it runs.
pub const TermLogin = struct { serial: u64, method: usize, tab: u64 = 0 };

/// The most of `log` kept; past it, its older half is dropped.
pub const max_log = 1 << 20;

/// A file the agent asks to read or write, in `gpa`.
pub const FileAsk = struct {
    id: Id,
    write: bool,
    path: []u8,
    line: ?u32 = null,
    limit: ?u32 = null,
    content: []u8 = "",
    /// Its number, which RIPTIDE's question about it keeps.
    serial: u64,
};

gpa: Allocator,
io: Io,
process: *Process,
client: acp.Client,
session: acp.Session,
lines: acp.Lines = .{},
output: std.ArrayList(u8) = .empty,
log: std.ArrayList(u8) = .empty,
state: State = .starting,
/// The agent's name and version, as it says; in `info_arena`.
agent: types.Agent = .{ .version = 0 },
info_arena: std.heap.ArenaAllocator,
/// Why the agent ended or what last failed, for the view; in `gpa`.
notice: []u8 = "",
/// How the process ended, once it has.
end: ?Process.End = null,
/// The folder and the servers of `session/new`, kept for after a login.
cwd: []u8,
/// The session to take up again instead of a new one (#536), by its ID;
/// empty for none.
again: []u8 = "",
/// Its title, kept until the agent gives one.
again_title: []u8 = "",
/// Set where the agent was started only to list its sessions (#581).
listing: ?sessions.Listing = null,
servers_arena: std.heap.ArenaAllocator,
servers: []const types.McpServer = &.{},
/// The agent's program and arguments, for its logins in a terminal.
argv: []const []const u8 = &.{},
term_login: ?TermLogin = null,
files: std.ArrayList(FileAsk) = .empty,
next_serial: u64 = 1,
term_asks: std.ArrayList(TermAsk) = .empty,
terminals: std.ArrayList(Term) = .empty,
next_terminal: u64 = 1,
/// Whether the user allowed its commands for the rest of the session (#554).
commands_allowed: bool = false,

/// Starts `argv` in the folder `cwd`, which is absolute, for a session
/// there with `servers`.
pub fn start(gpa: Allocator, io: Io, argv: []const []const u8, cwd: []const u8, servers: []const types.McpServer, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!*Connection {
    var o = options;
    o.cwd = cwd;
    o.input = true;
    o.split_errors = true;
    const self = try gpa.create(Connection);
    errdefer gpa.destroy(self);
    self.* = .{
        .gpa = gpa,
        .io = io,
        .process = undefined,
        .client = .init(gpa),
        .session = .init(gpa),
        .info_arena = .init(gpa),
        .cwd = &.{},
        .servers_arena = .init(gpa),
    };
    errdefer self.freeParts();
    self.cwd = try gpa.dupe(u8, cwd);
    self.servers = try copyServers(self.servers_arena.allocator(), servers);
    self.argv = try dupeAll(self.servers_arena.allocator(), argv);
    self.process = try Process.start(gpa, io, argv, o);
    errdefer self.process.finish();
    try self.send(try self.client.initialize(gpa, .{ .name = "riptide", .title = "RIPTIDE", .version = version }, .{ .read_files = true, .write_files = true, .terminal = true, .terminal_login = logins.offered(argv[0]), .boolean_options = true, .plans = true, .notices = true }));
    return self;
}

fn copyServers(a: Allocator, servers: []const types.McpServer) Allocator.Error![]const types.McpServer {
    const out = try a.alloc(types.McpServer, servers.len);
    for (servers, out) |s, *o| {
        o.* = .{ .name = try a.dupe(u8, s.name), .command = try a.dupe(u8, s.command), .args = try dupeAll(a, s.args), .env = try dupeEnv(a, s.env) };
    }
    return out;
}

fn dupeAll(a: Allocator, list: []const []const u8) Allocator.Error![]const []const u8 {
    const out = try a.alloc([]const u8, list.len);
    for (list, out) |x, *y| y.* = try a.dupe(u8, x);
    return out;
}

fn dupeEnv(a: Allocator, env: []const types.EnvVariable) Allocator.Error![]const types.EnvVariable {
    const out = try a.alloc(types.EnvVariable, env.len);
    for (env, out) |x, *y| y.* = .{ .name = try a.dupe(u8, x.name), .value = try a.dupe(u8, x.value) };
    return out;
}

/// Ends the turn, closes the agent's input and stops it after a second at
/// most, then frees it all.
pub fn finish(self: *Connection) void {
    if (self.session.running and self.state != .ended) self.cancel() catch {};
    self.process.closeInput();
    for (0..50) |_| {
        if (self.end != null) break;
        _ = self.poll() catch break;
        self.io.sleep(.fromMilliseconds(20), .awake) catch {};
    }
    self.process.finish();
    self.letGo();
}

/// An agent whose `process` an earlier interface started; what it said and
/// was asked is to be set (#787).
pub fn adopt(gpa: Allocator, io: Io, process: *Process) Allocator.Error!*Connection {
    const self = try gpa.create(Connection);
    self.* = .{
        .gpa = gpa,
        .io = io,
        .process = process,
        .client = .init(gpa),
        .session = .init(gpa),
        .info_arena = .init(gpa),
        .cwd = &.{},
        .servers_arena = .init(gpa),
    };
    return self;
}

/// Frees it all but the process, which another has.
pub fn letGo(self: *Connection) void {
    self.freeParts();
    self.gpa.destroy(self);
}

fn freeParts(self: *Connection) void {
    const gpa = self.gpa;
    self.client.deinit();
    self.session.deinit();
    self.lines.deinit(gpa);
    self.output.deinit(gpa);
    self.log.deinit(gpa);
    self.info_arena.deinit();
    self.servers_arena.deinit();
    gpa.free(self.notice);
    gpa.free(self.cwd);
    gpa.free(self.again);
    gpa.free(self.again_title);
    for (self.files.items) |*f| freeAsk(gpa, f);
    self.files.deinit(gpa);
    for (self.term_asks.items) |*t| t.arena.deinit();
    self.term_asks.deinit(gpa);
    for (self.terminals.items) |t| gpa.free(t.id);
    self.terminals.deinit(gpa);
}

fn freeAsk(gpa: Allocator, f: *FileAsk) void {
    if (f.id == .string) gpa.free(f.id.string);
    gpa.free(f.path);
    gpa.free(f.content);
}

/// Writes `body`, which it frees, to the agent.
pub fn send(self: *Connection, body: []u8) Allocator.Error!void {
    defer self.gpa.free(body);
    try self.write(body);
}

fn write(self: *Connection, body: []const u8) Allocator.Error!void {
    if (self.state == .ended) return;
    const framed = try acp.Lines.frame(self.gpa, body);
    defer self.gpa.free(framed);
    try self.process.write(framed);
}

pub fn setNotice(self: *Connection, text: []const u8) Allocator.Error!void {
    const copy = try self.gpa.dupe(u8, text);
    self.gpa.free(self.notice);
    self.notice = copy;
}

/// Handles what the agent sent since the last call; true when anything
/// changed.
pub fn poll(self: *Connection) Allocator.Error!bool {
    const before = .{ self.session.version, self.state, self.files.items.len, self.term_asks.items.len, self.log.items.len };
    try self.process.takeErrors(self.gpa, &self.log);
    self.output.clearRetainingCapacity();
    const end = try self.process.take(self.gpa, &self.output);
    try self.lines.feed(self.gpa, self.output.items);
    while (self.lines.next()) |line| {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        try self.handle(arena_state.allocator(), line);
    }
    if (end) |e| if (self.end == null) {
        self.end = e;
        self.state = .ended;
        if (self.session.running) self.session.ended(.other);
    };
    if (self.log.items.len > max_log) {
        const keep = self.log.items[self.log.items.len - max_log / 2 ..];
        @memmove(self.log.items[0..keep.len], keep);
        self.log.shrinkRetainingCapacity(keep.len);
    }
    const after = .{ self.session.version, self.state, self.files.items.len, self.term_asks.items.len, self.log.items.len };
    return !std.meta.eql(before, after);
}

fn handle(self: *Connection, arena: Allocator, line: []const u8) Allocator.Error!void {
    switch (try self.client.handle(arena, line)) {
        .none => {},
        .reply => |r| try self.send(try self.gpa.dupe(u8, r)),
        .started => |a| {
            if (a.version != types.protocol_version) {
                try self.setNotice(try arena.print("The agent speaks version {d} of the protocol; RIPTIDE speaks version {d}.", .{ a.version, types.protocol_version }));
                self.state = .ended;
                self.process.stop();
                return;
            }
            self.agent = try copyAgent(self.info_arena.allocator(), a);
            if (self.listing != null) return sessions.started(self);
            try self.beginSession();
        },
        .authenticated => try self.beginSession(),
        .session => |x| {
            try self.session.setId(x.id);
            try self.session.setState(x.state);
            if (self.session.title.len == 0 and self.again_title.len != 0) try self.session.apply(.{ .title = self.again_title });
            self.state = .ready;
        },
        .sessions => |p| try sessions.took(self, p),
        .options => |o| if (std.mem.eql(u8, o.session, self.session.id)) try self.session.setOptions(o.options),
        .mode => |m| if (std.mem.eql(u8, m.session, self.session.id)) try self.session.setMode(m.mode),
        .turn_ended => |t| if (std.mem.eql(u8, t.session, self.session.id)) self.session.ended(t.reason),
        .failed => |f| switch (f.asked) {
            .load_session, .resume_session => if (f.code == acp.Client.auth_required and self.agent.auth_methods.len != 0) {
                self.state = .logging_in;
                self.session.version += 1;
            } else {
                // what was replayed is not a conversation the agent has
                const version_now = self.session.version;
                self.session.deinit();
                self.session = .init(self.gpa);
                self.session.version = version_now + 1;
                try self.setNotice(try arena.print("The last session could not be continued, so this is a new one: {s}", .{f.message}));
                self.forgetAgain();
                try self.newSession();
            },
            .new_session => if (f.code == acp.Client.auth_required and self.agent.auth_methods.len != 0) {
                self.state = .logging_in;
                self.session.version += 1;
            } else {
                try self.setNotice(try arena.print("The agent made no session: {s}", .{f.message}));
                self.state = .ended;
                self.process.stop();
            },
            .list_sessions => try sessions.failed(self, f.code, f.message),
            .initialize => {
                try self.setNotice(try arena.print("The agent did not start: {s}", .{f.message}));
                self.state = .ended;
                self.process.stop();
            },
            .authenticate => {
                try self.setNotice(try arena.print("The login failed: {s}", .{f.message}));
                self.session.version += 1;
            },
            .prompt => {
                try self.setNotice(try arena.print("The prompt failed: {s}", .{f.message}));
                self.session.ended(.other);
            },
            .set_option, .set_mode => {
                try self.setNotice(try arena.print("The agent did not take the option: {s}", .{f.message}));
                self.session.version += 1;
            },
        },
        .update => |u| if (std.mem.eql(u8, u.session, self.session.id)) try self.session.apply(u.update),
        .permission => |p| {
            if (!std.mem.eql(u8, p.session, self.session.id)) return self.send(try acp.Client.answerPermission(self.gpa, p.id, null));
            // a question after the cancel is answered so at once
            if (self.session.canceling) return self.send(try acp.Client.answerPermission(self.gpa, p.id, null));
            try self.session.ask(p.id, p.tool, p.options);
        },
        .read_file => |r| try self.addAsk(r.id, false, r.path, r.line, r.limit, ""),
        .write_file => |w| try self.addAsk(w.id, true, w.path, null, null, w.content),
        .create_terminal => |t| try self.addTermAsk(t.id, t.session, .{ .create = .{ .command = t.command, .args = t.args, .env = t.env, .cwd = t.cwd, .limit = t.output_limit } }),
        .terminal => |t| try self.addTermAsk(t.id, t.session, .{ .terminal = .{ .id = t.terminal, .asked = t.asked } }),
    }
}

fn copyAgent(a: Allocator, agent: types.Agent) Allocator.Error!types.Agent {
    var out = agent;
    out.name = try a.dupe(u8, agent.name);
    out.title = try a.dupe(u8, agent.title);
    out.agent_version = try a.dupe(u8, agent.agent_version);
    const methods = try a.alloc(types.AuthMethod, agent.auth_methods.len);
    for (agent.auth_methods, methods) |m, *o| {
        const args = try a.alloc([]const u8, m.args.len);
        for (m.args, args) |x, *y| y.* = try a.dupe(u8, x);
        o.* = .{ .id = try a.dupe(u8, m.id), .name = try a.dupe(u8, m.name), .description = try a.dupe(u8, m.description), .kind = m.kind, .args = args, .env = try dupeEnv(a, m.env) };
    }
    out.auth_methods = methods;
    return out;
}

pub fn addAsk(self: *Connection, id: Id, is_write: bool, path: []const u8, line: ?u32, limit: ?u32, content: []const u8) Allocator.Error!void {
    const gpa = self.gpa;
    var f: FileAsk = .{ .id = id, .write = is_write, .path = try gpa.dupe(u8, path), .line = line, .limit = limit, .serial = self.next_serial };
    f.id = switch (id) {
        .number => id,
        .string => |s| .{ .string = gpa.dupe(u8, s) catch |err| {
            gpa.free(f.path);
            return err;
        } },
    };
    errdefer freeAsk(gpa, &f);
    f.content = try gpa.dupe(u8, content);
    try self.files.append(gpa, f);
    self.next_serial += 1;
}

/// Answers the file request at `i` with `body`, which it frees, and
/// forgets it.
pub fn answerFile(self: *Connection, i: usize, body: []u8) Allocator.Error!void {
    var f = self.files.orderedRemove(i);
    defer freeAsk(self.gpa, &f);
    try self.send(body);
}

fn addTermAsk(self: *Connection, id: Id, session: []const u8, what: @FieldType(TermAsk, "what")) Allocator.Error!void {
    if (!std.mem.eql(u8, session, self.session.id)) return self.send(try acp.Client.answerError(self.gpa, id, acp.Client.invalid_params, "No session has that ID."));
    var arena: std.heap.ArenaAllocator = .init(self.gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const copy: @FieldType(TermAsk, "what") = switch (what) {
        .create => |c| .{ .create = .{
            .command = try a.dupe(u8, c.command),
            .args = try dupeAll(a, c.args),
            .env = try dupeEnv(a, c.env),
            .cwd = if (c.cwd) |d| try a.dupe(u8, d) else null,
            .limit = c.limit,
        } },
        .terminal => |t| .{ .terminal = .{ .id = try a.dupe(u8, t.id), .asked = t.asked } },
    };
    const owned: Id = switch (id) {
        .number => id,
        .string => |s| .{ .string = try a.dupe(u8, s) },
    };
    try self.term_asks.append(self.gpa, .{ .arena = arena, .id = owned, .serial = self.next_serial, .what = copy });
    self.next_serial += 1;
}

/// Answers the terminal request at `i` with `body`, which it frees, and
/// forgets it.
pub fn answerTerm(self: *Connection, i: usize, body: []u8) Allocator.Error!void {
    var t = self.term_asks.orderedRemove(i);
    defer t.arena.deinit();
    try self.send(body);
}

/// A new terminal of the agent's, shown in the tab `tab`; its ID.
pub fn addTerminal(self: *Connection, tab: u64, limit: ?u64) Allocator.Error![]const u8 {
    const id = try self.gpa.print("term_{d}", .{self.next_terminal});
    errdefer self.gpa.free(id);
    try self.terminals.append(self.gpa, .{ .id = id, .tab = tab, .limit = limit });
    self.next_terminal += 1;
    return id;
}

/// The agent's terminal `id`.
pub fn terminalOf(self: *Connection, id: []const u8) ?*Term {
    for (self.terminals.items) |*t| if (std.mem.eql(u8, t.id, id)) return t;
    return null;
}

/// Takes up the session asked for, where the agent can (its conversation
/// replayed, else without it), or makes a new one.
fn beginSession(self: *Connection) Allocator.Error!void {
    if (self.again.len == 0) return self.newSession();
    if (!self.agent.load_session and !self.agent.resume_session) {
        try self.setNotice("The agent cannot continue a session, so this is a new one.");
        self.forgetAgain();
        return self.newSession();
    }
    // the replay comes before the answer
    try self.session.setId(self.again);
    try self.send(if (self.agent.load_session)
        try self.client.loadSession(self.gpa, self.again, self.cwd, self.servers)
    else
        try self.client.resumeSession(self.gpa, self.again, self.cwd, self.servers));
}

fn forgetAgain(self: *Connection) void {
    self.gpa.free(self.again);
    self.again = "";
    self.gpa.free(self.again_title);
    self.again_title = "";
}

fn newSession(self: *Connection) Allocator.Error!void {
    try self.send(try self.client.newSession(self.gpa, self.cwd, self.servers));
}

/// Logs in by the agent's method `method_id`, then makes the session.
pub fn login(self: *Connection, method_id: []const u8) Allocator.Error!void {
    if (self.state != .logging_in) return;
    try self.send(try self.client.authenticate(self.gpa, method_id));
}

/// Asks for the session again, after a login of the user's own.
pub fn retry(self: *Connection) Allocator.Error!void {
    if (self.state != .logging_in) return;
    try self.beginSession();
}

/// The session's option of the ID `id`.
pub fn option(self: *const Connection, id: []const u8) ?acp.options.Option {
    for (self.session.options) |o| if (std.mem.eql(u8, o.id, id)) return o;
    return null;
}

/// Asks the agent to set `o` to `value`: one of its choices, or `on` or
/// `off`. Nothing for a value it does not have.
pub fn setOption(self: *Connection, o: acp.options.Option, value: []const u8) Allocator.Error!void {
    if (self.state != .ready) return;
    const id = self.session.id;
    const body = switch (o.value) {
        .boolean => try self.client.setOption(self.gpa, id, o.id, .{ .boolean = std.mem.eql(u8, value, "on") }),
        .select => |s| for (s.choices) |x| {
            if (!std.mem.eql(u8, x.value, value)) continue;
            break if (self.session.modes) try self.client.setMode(self.gpa, id, value) else try self.client.setOption(self.gpa, id, o.id, .{ .select = value });
        } else return,
    };
    try self.send(body);
    try self.setNotice("");
}

/// Whether a prompt can be sent now.
pub fn canPrompt(self: *const Connection) bool {
    return self.state == .ready and !self.session.running;
}

/// Sends `text` as a prompt; false where a turn runs or there is no
/// session.
pub fn prompt(self: *Connection, text: []const u8) Allocator.Error!bool {
    return self.promptBlocks(&.{.{ .text = text }}, text);
}

/// Sends `blocks` as a prompt, the transcript showing it as `shown`;
/// false where a turn runs or there is no session.
pub fn promptBlocks(self: *Connection, blocks: []const types.PromptBlock, shown: []const u8) Allocator.Error!bool {
    if (!self.canPrompt()) return false;
    try self.send(try self.client.prompt(self.gpa, self.session.id, blocks));
    try self.session.prompted(shown);
    try self.setNotice("");
    return true;
}

/// Cancels the turn: each permission asked answered `cancelled`, then
/// `session/cancel`.
pub fn cancel(self: *Connection) Allocator.Error!void {
    if (!self.session.running or self.session.canceling) return;
    var bodies: std.ArrayList([]u8) = .empty;
    defer {
        for (bodies.items) |b| self.gpa.free(b);
        bodies.deinit(self.gpa);
    }
    try self.session.cancel(self.gpa, &bodies);
    for (bodies.items) |b| try self.write(b);
    try self.send(try acp.Client.cancel(self.gpa, self.session.id));
}

/// The user's choice of `option_id` for the permission request about the
/// tool call `tool_id`.
pub fn choose(self: *Connection, tool_id: []const u8, option_id: []const u8) Allocator.Error!void {
    const asked = self.session.askedAbout(tool_id) orelse return;
    const body = try self.session.answer(self.gpa, asked.id, option_id) orelse return;
    try self.send(body);
}

test {
    _ = @import("_test/Connection.zig");
}
