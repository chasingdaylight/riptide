//! RIPTIDE's own MCP server (#460; "Coding agents" in the design): the
//! agents of its terminal tabs reach it through the relay `riptide mcp`,
//! which they start, over an endpoint of the window's that only the user
//! can open. The endpoint starts with the first agent's tab, with a name
//! and a token of 128 random bits made then; the tab's environment carries
//! both, and this process's ID for the relay to check. Each connection is
//! a client with a server of its own (its era of the protocol); its tool
//! calls are answered on the interface's thread at the end of the next
//! frame's build, from the state the views were built from; a call that
//! waits for the engine is asked again for a few frames, and one that
//! waits for the user's answer to RIPTIDE's question until it is given.
//! In a project the user trusts (`trust.zig`, #588), the agents control the
//! debugger without asking once the user's `agents_control_debugger` is 1.
const std = @import("std");
const rstd = @import("rstd");
const Endpoint = @import("Endpoint.zig");
const Frame = @import("../Frame.zig");
const Question = @import("Question.zig");
const settings_text = @import("../settings_text.zig");
const agent_tools = @import("tools.zig");
const Var = @import("../terminal/Pty.zig").Var;
const Wake = @import("../../project/Process.zig").Wake;
const version = @import("build_options").version;

const Allocator = std.mem.Allocator;
const Server = rstd.mcp.Server;
const Mcp = @This();

/// The variables of an agent's tab that the relay reads.
pub const pipe_var = "RIPTIDE_MCP_PIPE";
pub const token_var = "RIPTIDE_MCP_TOKEN";
pub const pid_var = "RIPTIDE_PID";

pub const info: Server.Info = .{
    .name = "riptide",
    .version = version,
    .instructions = "Tools of RIPTIDE, the IDE whose terminal tab this agent runs in.",
};

const Session = struct { conn: u32, server: Server };

/// A tool call not answered yet: its message, handled again each frame,
/// and its number, which RIPTIDE's question about it keeps.
const Waiting = struct { conn: u32, body: []u8, serial: u64, tries: u32 = 0 };

/// The user's file's setting that lets the agents of a trusted project
/// control the debugger.
pub const allow_setting = "agents_control_debugger";

/// How many frames a call waits for what the engine has not read yet:
/// about a second.
pub const max_tries = 60;

gpa: Allocator,
/// Set by the window; none in tests that start no endpoint.
starter: ?Endpoint.Starter = null,
wake: ?Wake = null,
/// This process's ID, which the relay checks the endpoint's against.
pid: u32 = 0,
/// The program the agents start as the relay, `riptide mcp`; set by the
/// window.
exe: []const u8 = "",
/// What each session's server says it is.
server_info: Server.Info = info,
tools: []const Server.Tool = &agent_tools.list,
answer: agent_tools.AnswerFn = agent_tools.answer,
endpoint: ?Endpoint = null,
/// Set once the endpoint could not start, so that it is not tried again.
failed: bool = false,
name_buf: [64]u8 = undefined,
name_len: usize = 0,
/// 128 bits in hexadecimal.
token: [32]u8 = undefined,
sessions: std.ArrayList(Session) = .empty,
waiting: std.ArrayList(Waiting) = .empty,
next_serial: u64 = 1,
/// The question asked about a waiting call, if one is.
question: Question = .{},
/// The user's `agents_control_debugger`: the debugger's tools that change
/// something run without asking in a trusted project (`trust.zig`); off by
/// default (#683).
allow_control: bool = false,

pub fn deinit(self: *Mcp) void {
    if (self.endpoint) |e| e.close();
    self.sessions.deinit(self.gpa);
    for (self.waiting.items) |w| self.gpa.free(w.body);
    self.waiting.deinit(self.gpa);
    self.question.deinit(self.gpa);
}

/// The user's answer about call `serial`, asked in RIPTIDE's popup with
/// `title` and `detail` once its turn comes; null until it is given.
pub fn confirm(self: *Mcp, serial: u64, title: []const u8, detail: []const u8) Allocator.Error!?bool {
    return self.question.confirm(self.gpa, serial, title, detail);
}

/// The question the popup shows, while it is not answered.
pub fn asked(self: *const Mcp) ?*const Question.Asked {
    return self.question.shown();
}

/// The user's Yes or No to the question shown.
pub fn answerAsked(self: *Mcp, yes: bool) void {
    self.question.answer(yes);
}

/// Reads the user's file's `text`.
pub fn readUser(self: *Mcp, text: []const u8) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try rstd.metadesk.parseText(arena, "", text);
    if (try settings_text.value(arena, parsed.root, allow_setting)) |v| self.allow_control = settings_text.flag(v) orelse false;
}

/// The user's file's setting, in `gpa`; empty for the default.
pub fn writeUser(self: *const Mcp, gpa: Allocator) Allocator.Error![]u8 {
    if (!self.allow_control) return gpa.dupe(u8, "");
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    return gpa.dupe(u8, try settings_text.setting(arena_state.allocator(), allow_setting, "1"));
}

/// The endpoint's name, empty until it started.
pub fn name(self: *const Mcp) []const u8 {
    return self.name_buf[0..self.name_len];
}

/// Starts the endpoint if it is not running; whether it runs.
pub fn ensure(self: *Mcp, io: ?std.Io) Allocator.Error!bool {
    if (self.endpoint != null) return true;
    if (self.failed) return false;
    const st = self.starter orelse return false;
    const the_io = io orelse return false;
    var secret: [16]u8 = undefined;
    var salt: [8]u8 = undefined;
    the_io.randomSecure(&secret) catch {
        self.failed = true;
        return false;
    };
    the_io.random(&salt);
    self.token = std.fmt.bytesToHex(secret, .lower);
    // at most 39 bytes
    const n = std.fmt.bufPrint(&self.name_buf, "riptide-mcp-{d}-{s}", .{ self.pid, &std.fmt.bytesToHex(salt, .lower) }) catch unreachable;
    self.name_len = n.len;
    self.endpoint = st.start(st.ctx, self.gpa, self.name(), &self.token, self.wake) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotStart => {
            self.failed = true;
            return false;
        },
    };
    return true;
}

/// The variables an agent's tab is given, in `arena`; none while the
/// endpoint does not run.
pub fn env(self: *const Mcp, arena: Allocator) Allocator.Error![]const Var {
    if (self.endpoint == null) return &.{};
    return arena.dupe(Var, &.{
        .{ .name = pipe_var, .value = self.name() },
        .{ .name = token_var, .value = &self.token },
        .{ .name = pid_var, .value = try arena.print("{d}", .{self.pid}) },
    });
}

/// Answers what the clients sent since the last frame, but for the tool
/// calls, which wait for `answerCalls`.
pub fn poll(self: *Mcp, arena: Allocator) Allocator.Error!void {
    const e = self.endpoint orelse return;
    var events: std.ArrayList(Endpoint.Event) = .empty;
    try e.take(arena, &events);
    for (events.items) |ev| switch (ev) {
        .message => |m| {
            const s = try self.session(m.conn);
            switch (try s.server.handle(arena, m.body)) {
                .none => {},
                .canceled => |id| try self.drop(arena, m.conn, id),
                .reply => |r| try e.send(m.conn, r),
                .call => {
                    const body = try self.gpa.dupe(u8, m.body);
                    errdefer self.gpa.free(body);
                    try self.waiting.append(self.gpa, .{ .conn = m.conn, .body = body, .serial = self.next_serial });
                    self.next_serial += 1;
                },
            }
        },
        .closed => |conn| {
            for (self.sessions.items, 0..) |s, i| if (s.conn == conn) {
                _ = self.sessions.swapRemove(i);
                break;
            };
            var i: usize = 0;
            while (i < self.waiting.items.len) {
                if (self.waiting.items[i].conn == conn) self.remove(i) else i += 1;
            }
        },
    };
}

/// Answers the tool calls waiting, at the end of a frame's build; whether
/// another frame is wanted: for a call that waits for the engine, or for
/// what an answer queued.
pub fn answerCalls(self: *Mcp, fr: *Frame, arena: Allocator) Allocator.Error!bool {
    const e = self.endpoint orelse return false;
    var more = false;
    const asked_before = self.question.about();
    var i: usize = 0;
    while (i < self.waiting.items.len) {
        const w = &self.waiting.items[i];
        const c = try self.callOf(arena, w.*) orelse {
            self.remove(i);
            continue;
        };
        const last = w.tries + 1 >= max_tries;
        switch (try self.answer(fr, arena, .{ .call = c, .last = last, .serial = w.serial })) {
            .answer => |a| {
                const texts = try std.mem.concat(arena, []const u8, &.{ &.{a.text}, a.more });
                try e.send(w.conn, try Server.toolResultTexts(arena, c.id, texts, a.is_error));
                self.remove(i);
                more = true;
            },
            .asking => i += 1,
            .later => if (last) {
                try e.send(w.conn, try Server.toolResult(arena, c.id, "The debugger's engine did not answer in time.", true));
                self.remove(i);
            } else {
                w.tries += 1;
                i += 1;
                more = true;
            },
        }
    }
    // a question about a call no longer waiting is withdrawn
    if (self.question.about()) |n| {
        for (self.waiting.items) |w| {
            if (w.serial == n) break;
        } else self.question.clear(self.gpa);
    }
    // a new question is shown in the next frame
    if (self.question.about()) |n| if (asked_before != n) {
        more = true;
    };
    return more;
}

/// Whether the call `serial` still waits for its answer: false once it
/// was answered or canceled, or its client went.
pub fn isWaiting(self: *const Mcp, serial: u64) bool {
    for (self.waiting.items) |w| if (w.serial == serial) return true;
    return false;
}

/// Sends `body` to every client that made the handshake.
pub fn broadcast(self: *Mcp, body: []const u8) Allocator.Error!void {
    const e = self.endpoint orelse return;
    for (self.sessions.items) |s| if (s.server.legacy != null) try e.send(s.conn, body);
}

/// Whether a client made the handshake and is still there.
pub fn connected(self: *const Mcp) bool {
    return self.clientCount() != 0;
}

/// How many clients made the handshake and are still there.
pub fn clientCount(self: *const Mcp) usize {
    var n: usize = 0;
    for (self.sessions.items) |s| n += @intFromBool(s.server.legacy != null);
    return n;
}

/// The call a waiting message makes, handled again; null where it makes
/// none any more.
fn callOf(self: *Mcp, arena: Allocator, w: Waiting) Allocator.Error!?Server.Call {
    const s = try self.session(w.conn);
    return switch (try s.server.handle(arena, w.body)) {
        .call => |c| c,
        else => null,
    };
}

/// The call of `id` that `conn` canceled, not answered.
fn drop(self: *Mcp, arena: Allocator, conn: u32, id: rstd.lsp.jsonrpc.Id) Allocator.Error!void {
    for (self.waiting.items, 0..) |w, i| {
        if (w.conn != conn) continue;
        const c = try self.callOf(arena, w) orelse continue;
        if (c.id.eql(id)) return self.remove(i);
    }
}

fn remove(self: *Mcp, i: usize) void {
    self.gpa.free(self.waiting.items[i].body);
    _ = self.waiting.orderedRemove(i);
}

fn session(self: *Mcp, conn: u32) Allocator.Error!*Session {
    for (self.sessions.items) |*s| if (s.conn == conn) return s;
    try self.sessions.append(self.gpa, .{ .conn = conn, .server = .{ .info = self.server_info, .tools = self.tools } });
    return &self.sessions.items[self.sessions.items.len - 1];
}

test {
    _ = @import("_test/Mcp.zig");
}
