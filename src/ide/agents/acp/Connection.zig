//! One agent of the Agent Client Protocol, for an Agent tab (#467; "The
//! Agent Client Protocol, as the other path" in the design): its process,
//! started without a console as a language server is
//! (`project.Process`), and its protocol (`rstd.acp`): the start, a login
//! where the agent wants one, a session in the project's folder with
//! RIPTIDE's MCP server, the turns, the permission requests and the
//! cancel. The files the agent asks to read or write wait in `files` for
//! the window to answer (`files.zig`). What the agent writes to its
//! standard error is kept in `log`.

const std = @import("std");
const rstd = @import("rstd");
const Process = @import("../../../project/Process.zig");
const version = @import("build_options").version;

const Allocator = std.mem.Allocator;
const Io = std.Io;
const acp = rstd.acp;
const types = acp.types;
const Id = rstd.lsp.jsonrpc.Id;
const Connection = @This();

pub const State = enum { starting, logging_in, ready, ended };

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
servers_arena: std.heap.ArenaAllocator,
servers: []const types.McpServer = &.{},
files: std.ArrayList(FileAsk) = .empty,
next_serial: u64 = 1,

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
    self.process = try Process.start(gpa, io, argv, o);
    errdefer self.process.finish();
    try self.send(try self.client.initialize(gpa, .{ .name = "riptide", .title = "RIPTIDE", .version = version }, .{ .read_files = true, .write_files = true }));
    return self;
}

fn copyServers(a: Allocator, servers: []const types.McpServer) Allocator.Error![]const types.McpServer {
    const out = try a.alloc(types.McpServer, servers.len);
    for (servers, out) |s, *o| {
        const args = try a.alloc([]const u8, s.args.len);
        for (s.args, args) |x, *y| y.* = try a.dupe(u8, x);
        const env = try a.alloc(types.EnvVariable, s.env.len);
        for (s.env, env) |x, *y| y.* = .{ .name = try a.dupe(u8, x.name), .value = try a.dupe(u8, x.value) };
        o.* = .{ .name = try a.dupe(u8, s.name), .command = try a.dupe(u8, s.command), .args = args, .env = env };
    }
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
    for (self.files.items) |*f| freeAsk(gpa, f);
    self.files.deinit(gpa);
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

fn setNotice(self: *Connection, text: []const u8) Allocator.Error!void {
    const copy = try self.gpa.dupe(u8, text);
    self.gpa.free(self.notice);
    self.notice = copy;
}

/// Handles what the agent sent since the last call; true when anything
/// changed.
pub fn poll(self: *Connection) Allocator.Error!bool {
    const before = .{ self.session.version, self.state, self.files.items.len, self.log.items.len };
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
    const after = .{ self.session.version, self.state, self.files.items.len, self.log.items.len };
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
            try self.newSession();
        },
        .authenticated => try self.newSession(),
        .session => |id| {
            try self.session.setId(id);
            self.state = .ready;
        },
        .turn_ended => |t| if (std.mem.eql(u8, t.session, self.session.id)) self.session.ended(t.reason),
        .failed => |f| switch (f.asked) {
            .new_session => if (f.code == acp.Client.auth_required and self.agent.auth_methods.len != 0) {
                self.state = .logging_in;
                self.session.version += 1;
            } else {
                try self.setNotice(try arena.print("The agent made no session: {s}", .{f.message}));
                self.state = .ended;
                self.process.stop();
            },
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
        o.* = .{ .id = try a.dupe(u8, m.id), .name = try a.dupe(u8, m.name), .description = try a.dupe(u8, m.description), .kind = m.kind, .args = args };
    }
    out.auth_methods = methods;
    return out;
}

fn addAsk(self: *Connection, id: Id, is_write: bool, path: []const u8, line: ?u32, limit: ?u32, content: []const u8) Allocator.Error!void {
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
    try self.newSession();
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
