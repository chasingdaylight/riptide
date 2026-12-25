//! How an agent's terminal tab starts (#460): with the variables that lead
//! the relay to RIPTIDE's MCP server, and, for Claude Code, the server
//! given on its command line (`--mcp-config`, inline JSON) and the port of
//! its own `ide` server (#464). opencode takes
//! no configuration at start: its entry is shown for the user to add once
//! (`opencodeEntry`), never written by RIPTIDE.
const std = @import("std");
const Frame = @import("../Frame.zig");
const Terminals = @import("../terminal/Terminals.zig");
const Var = @import("../terminal/Pty.zig").Var;

const Allocator = std.mem.Allocator;

/// The tab of the profile `expr`: an agent's with the server's variables.
pub fn start(fr: *Frame, arena: Allocator, expr: []const u8) Allocator.Error!Terminals.Start {
    const command = fr.terminals.profiles.commandOf(expr);
    const cwd = if (fr.projects.current) |*pr| pr.root else "";
    const profile_env = fr.terminals.profiles.envOf(expr);
    const agent = fr.terminals.profiles.agentOf(expr) orelse return .{ .command = command, .cwd = cwd, .env = profile_env };
    // the files as they are before the first agent's tab of this folder
    const ch = &fr.agent_changes;
    if (fr.io) |io| if (cwd.len != 0 and (!ch.started or !std.mem.eql(u8, ch.root, cwd))) try ch.begin(io, cwd);
    var env: std.ArrayList(Var) = .empty;
    try env.appendSlice(arena, profile_env);
    var full = command;
    if (try fr.mcp.ensure(fr.io) and fr.mcp.exe.len != 0) {
        if (agent == .claude) full = try std.mem.concat(arena, u8, &.{ command, " --mcp-config ", try quoteArg(arena, try claudeConfig(arena, fr.mcp.exe)) });
        try env.appendSlice(arena, try fr.mcp.env(arena));
    }
    // Claude Code's own server, which it finds by the port (#464)
    if (agent == .claude and try fr.claude_ide.ensure(fr)) try env.appendSlice(arena, try fr.claude_ide.env(arena));
    return .{ .command = full, .cwd = cwd, .env = env.items, .agent = agent };
}

/// The server as `--mcp-config` takes it: the relay `EXE mcp` over stdio.
pub fn claudeConfig(arena: Allocator, exe: []const u8) Allocator.Error![]u8 {
    return std.json.Stringify.valueAlloc(arena, .{ .mcpServers = .{ .riptide = .{
        .type = "stdio",
        .command = exe,
        .args = [_][]const u8{"mcp"},
    } } }, .{});
}

/// The entry of opencode's configuration that adds the server, the same
/// for every project.
pub fn opencodeEntry(arena: Allocator, exe: []const u8) Allocator.Error![]u8 {
    return std.json.Stringify.valueAlloc(arena, .{ .mcp = .{ .riptide = .{
        .type = "local",
        .command = [_][]const u8{ exe, "mcp" },
    } } }, .{});
}

/// `arg` quoted for a Windows command line, as the C runtime reads one
/// back: in quotes, backslashes doubled where a quote follows them, and
/// quotes escaped.
pub fn quoteArg(arena: Allocator, arg: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.append(arena, '"');
    var slashes: usize = 0;
    for (arg) |c| {
        if (c == '\\') {
            slashes += 1;
            continue;
        }
        const n = if (c == '"') slashes * 2 + 1 else slashes;
        try out.appendNTimes(arena, '\\', n);
        slashes = 0;
        try out.append(arena, c);
    }
    try out.appendNTimes(arena, '\\', slashes * 2);
    try out.append(arena, '"');
    return out.items;
}

test {
    _ = @import("_test/launch.zig");
}
