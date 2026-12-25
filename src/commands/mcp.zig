//! riptide mcp: the relay a coding agent starts to reach RIPTIDE's MCP
//! server (#460). In an agent's terminal tab its environment names the
//! window's pipe, the token and the window's process; the relay checks
//! that the pipe is that process's, sends the token, and copies messages
//! both ways, a line each. Outside such a tab it answers alone, with no
//! tools.

const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");
const Mcp = @import("../ide/agents/Mcp.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Server = rstd.mcp.Server;

/// Relays standard input and output to the window's server. Returns the
/// program's exit code.
pub fn run(gpa: Allocator, io: Io, environ: *const std.process.Environ.Map) !u8 {
    if (sysinfo.target.os.tag == .windows) {
        if (environ.get(Mcp.pipe_var)) |name| if (environ.get(Mcp.token_var)) |token| if (environ.get(Mcp.pid_var)) |pid| return relay(gpa, io, name, token, pid);
    }
    return serveAlone(gpa, io);
}

fn relay(gpa: Allocator, io: Io, name: []const u8, token: []const u8, pid: []const u8) !u8 {
    const pipe = rstd.windows.pipe;
    const c = pipe.connect(gpa, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            say(io, "riptide mcp: RIPTIDE's window that started this is not there\n");
            return 1;
        },
    };
    defer c.close();
    const want = std.fmt.parseInt(u32, pid, 10) catch 0;
    if (c.peerProcessId(false) != want) {
        say(io, "riptide mcp: the pipe is not RIPTIDE's window's\n");
        return 1;
    }
    c.writeAll(token) catch return 1;
    c.writeAll("\n") catch return 1;
    // the agent's side ends the process when its input ends
    const input = try std.Thread.spawn(.{}, copyInput, .{ io, c });
    input.detach();
    var buf: [8192]u8 = undefined;
    const stdout = rstd.io.stdout();
    while (true) {
        const n = c.read(&buf) catch return 0;
        stdout.writeStreamingAll(io, buf[0..n]) catch return 0;
    }
}

/// A message on standard error, which the agent keeps in its log.
fn say(io: Io, text: []const u8) void {
    rstd.io.stderr().writeStreamingAll(io, text) catch {};
}

fn copyInput(io: Io, c: rstd.windows.pipe.Connection) void {
    var buf: [8192]u8 = undefined;
    const stdin = rstd.io.stdin();
    while (true) {
        const n = stdin.readStreaming(io, &.{&buf}) catch break;
        c.writeAll(buf[0..n]) catch break;
    }
    std.process.exit(0);
}

/// Answers on standard input and output with no tools, as outside an
/// agent's tab of RIPTIDE.
fn serveAlone(gpa: Allocator, io: Io) !u8 {
    var server: Server = .{ .info = .{
        .name = Mcp.info.name,
        .version = Mcp.info.version,
        .instructions = "RIPTIDE's tools are offered only to an agent started in a terminal tab of RIPTIDE.",
    }, .tools = &.{} };
    var lines: rstd.mcp.Lines = .{};
    defer lines.deinit(gpa);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    var buf: [8192]u8 = undefined;
    const stdin = rstd.io.stdin();
    const stdout = rstd.io.stdout();
    while (true) {
        const n = stdin.readStreaming(io, &.{&buf}) catch return 0;
        try lines.feed(gpa, buf[0..n]);
        while (lines.next()) |line| {
            _ = arena_state.reset(.retain_capacity);
            const arena = arena_state.allocator();
            switch (try server.handle(arena, line)) {
                .none, .canceled => {},
                .reply => |r| stdout.writeStreamingAll(io, try rstd.mcp.Lines.frame(arena, r)) catch return 0,
                // no tool is listed, so none is called
                .call => |call| stdout.writeStreamingAll(io, try rstd.mcp.Lines.frame(arena, try Server.toolResult(arena, call.id, "No tools here", true))) catch return 0,
            }
        }
    }
}
