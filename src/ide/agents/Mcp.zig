//! RIPTIDE's own MCP server (#460; "Coding agents" in the design): the
//! agents of its terminal tabs reach it through the relay `riptide mcp`,
//! which they start, over an endpoint of the window's that only the user
//! can open. The endpoint starts with the first agent's tab, with a name
//! and a token of 128 random bits made then; the tab's environment carries
//! both, and this process's ID for the relay to check. Each connection is
//! a client with a server of its own (its era of the protocol), answered
//! on the interface's thread at the next frame.
const std = @import("std");
const rstd = @import("rstd");
const Endpoint = @import("Endpoint.zig");
const Frame = @import("../Frame.zig");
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

gpa: Allocator,
/// Set by the window; none in tests that start no endpoint.
starter: ?Endpoint.Starter = null,
wake: ?Wake = null,
/// This process's ID, which the relay checks the endpoint's against.
pid: u32 = 0,
/// The program the agents start as the relay, `riptide mcp`; set by the
/// window.
exe: []const u8 = "",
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

pub fn deinit(self: *Mcp) void {
    if (self.endpoint) |e| e.close();
    self.sessions.deinit(self.gpa);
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

/// Answers what the clients sent since the last frame.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const self = &fr.mcp;
    const e = self.endpoint orelse return;
    var events: std.ArrayList(Endpoint.Event) = .empty;
    try e.take(arena, &events);
    for (events.items) |ev| switch (ev) {
        .message => |m| {
            const s = try self.session(m.conn);
            switch (try s.server.handle(arena, m.body)) {
                .none, .canceled => {},
                .reply => |r| try e.send(m.conn, r),
                .call => |c| {
                    const a = try self.answer(fr, arena, c);
                    try e.send(m.conn, try Server.toolResult(arena, c.id, a.text, a.is_error));
                },
            }
        },
        .closed => |conn| for (self.sessions.items, 0..) |s, i| {
            if (s.conn == conn) {
                _ = self.sessions.swapRemove(i);
                break;
            }
        },
    };
}

fn session(self: *Mcp, conn: u32) Allocator.Error!*Session {
    for (self.sessions.items) |*s| if (s.conn == conn) return s;
    try self.sessions.append(self.gpa, .{ .conn = conn, .server = .{ .info = info, .tools = self.tools } });
    return &self.sessions.items[self.sessions.items.len - 1];
}

test {
    _ = @import("_test/Mcp.zig");
}
