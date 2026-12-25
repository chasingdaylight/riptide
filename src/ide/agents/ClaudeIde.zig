//! Claude Code's `ide` server (#464; "Coding agents" in the design), the
//! one its VS Code and JetBrains extensions run for it, made as the
//! third-party editors make it (claudecode.nvim's `PROTOCOL.md`), since
//! Anthropic documents only the lock file, the token's header and the
//! loopback. It is MCP on a WebSocket on the loopback
//! (`src/gui/agent_socket.zig`), started with the first Claude Code tab:
//! a lock file `ide/PORT.lock` in Claude's folder (`CLAUDE_CONFIG_DIR`,
//! else the user's `.claude`) names the port's token and the project's
//! folder, and the tab's environment the port. Its notifications give the
//! selection as it changes and Send Reference to Agent's at-mention; its
//! tools are `ide_tools.zig`'s, and its proposed edits `Proposals.zig`'s
//! (#465).
const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");
const Mcp = @import("Mcp.zig");
const ide_selection = @import("ide_selection.zig");
const ide_diffs = @import("ide_diffs.zig");
const ide_tools = @import("ide_tools.zig");
const Proposals = @import("Proposals.zig");
const stale_locks = @import("stale_locks.zig");
const Var = @import("../terminal/Pty.zig").Var;
const version = @import("build_options").version;

const Allocator = std.mem.Allocator;
const Io = std.Io;
const ClaudeIde = @This();

/// The variables of a Claude Code tab that lead it to this server.
pub const port_var = "CLAUDE_CODE_SSE_PORT";
pub const enable_var = "ENABLE_IDE_INTEGRATION";

/// The lock file's `ideName`.
pub const ide_name = "RIPTIDE";

pub const info: rstd.mcp.Server.Info = .{ .name = "riptide-ide", .version = version };

core: Mcp,
/// Where the lock files go, set by the window; none in tests, which then
/// write no lock file.
config_dir: ?[]const u8 = null,
/// The lock file written, and the folder it names; in `core.gpa`.
lock_path: ?[]u8 = null,
lock_root: []u8 = "",
/// Whether a process runs, set by the window: with it, the lock files that
/// RIPTIDEs no longer running left are deleted as this one's is first
/// written (`stale_locks.zig`).
running: ?stale_locks.Running = null,
/// The selection last sent, as `selection_changed`'s parameters (JSON), in
/// `core.gpa`.
latest: ?[]u8 = null,
sent: ?ide_selection.Mark = null,
/// How many clients had made the handshake at the last frame, for a new
/// one to be sent the selection.
clients: usize = 0,
/// Claude Code's `openDiff` calls waiting for the user.
proposals: Proposals,

pub fn init(gpa: Allocator) ClaudeIde {
    return .{
        .core = .{ .gpa = gpa, .server_info = info, .tools = &ide_tools.list, .answer = ide_tools.answer },
        .proposals = .init(gpa),
    };
}

/// Sets its tools again (`Frame.bind`).
pub fn bind(self: *ClaudeIde) void {
    self.core.bind(&ide_tools.list, ide_tools.answer);
}

/// Ends the server and deletes its lock file.
pub fn deinit(self: *ClaudeIde, io: ?Io) void {
    self.removeLock(io);
    self.core.deinit();
    self.proposals.deinit();
    const gpa = self.core.gpa;
    gpa.free(self.lock_root);
    if (self.latest) |l| gpa.free(l);
}

/// Claude Code's folder, where its lock files go: `CLAUDE_CONFIG_DIR`,
/// else `.claude` in the user's profile; null where neither is set.
pub fn folderOf(arena: Allocator, environ: *const std.process.Environ.Map) Allocator.Error!?[]const u8 {
    if (environ.get("CLAUDE_CONFIG_DIR")) |d| if (d.len != 0) return d;
    const home = environ.get("USERPROFILE") orelse return null;
    if (home.len == 0) return null;
    return try std.Io.Dir.path.join(arena, &.{ home, ".claude" });
}

/// The port the server listens on; 0 while it does not run.
pub fn port(self: *const ClaudeIde) u16 {
    return if (self.core.endpoint) |e| e.port else 0;
}

/// Starts the server if it is not running, with its lock file; whether it
/// runs.
pub fn ensure(self: *ClaudeIde, fr: *Frame) Allocator.Error!bool {
    if (!try self.core.ensure(fr.io)) return false;
    if (self.lock_path == null) try self.writeLock(fr);
    return true;
}

/// The variables a Claude Code tab is given, in `arena`; none while the
/// server does not run.
pub fn env(self: *const ClaudeIde, arena: Allocator) Allocator.Error![]const Var {
    if (self.port() == 0) return &.{};
    return arena.dupe(Var, &.{
        .{ .name = port_var, .value = try arena.print("{d}", .{self.port()}) },
        .{ .name = enable_var, .value = "true" },
    });
}

/// Takes what the clients sent, at the start of a frame; the lock file
/// written again where the project's folder changed.
pub fn poll(self: *ClaudeIde, fr: *Frame, arena: Allocator) Allocator.Error!void {
    try self.core.poll(arena);
    if (self.lock_path == null) return;
    const root = if (fr.projects.current) |*p| p.root else "";
    if (!std.mem.eql(u8, root, self.lock_root)) try self.writeLock(fr);
}

/// Answers the tool calls and sends the selection where it changed, at the
/// end of a frame's build; whether another frame is wanted.
pub fn endFrame(self: *ClaudeIde, fr: *Frame, arena: Allocator) Allocator.Error!bool {
    ide_diffs.endFrame(fr);
    const more = try self.core.answerCalls(fr, arena);
    try self.sendSelection(fr, arena);
    return more;
}

fn sendSelection(self: *ClaudeIde, fr: *Frame, arena: Allocator) Allocator.Error!void {
    if (self.core.endpoint == null) return;
    const clients = self.core.clientCount();
    const joined = clients > self.clients;
    self.clients = clients;
    const mark = ide_selection.markOf(fr) orelse return;
    if (!joined) if (self.sent) |s| if (std.meta.eql(s, mark)) return;
    self.sent = mark;
    const sel = try ide_selection.current(fr, arena) orelse return;
    const params = try std.json.Stringify.valueAlloc(self.core.gpa, sel, .{});
    if (self.latest) |l| self.core.gpa.free(l);
    self.latest = params;
    try self.core.broadcast(try notification(arena, "selection_changed", params));
}

/// Gives the clients the file `file` and its lines, 1-based (none for the
/// whole file), as Claude Code's at-mention; whether one was there.
pub fn mention(self: *ClaudeIde, arena: Allocator, file: []const u8, lines: ?[2]u64) Allocator.Error!bool {
    if (!self.core.connected()) return false;
    const params = if (lines) |l|
        try std.json.Stringify.valueAlloc(arena, .{ .filePath = file, .lineStart = l[0] - 1, .lineEnd = l[1] - 1 }, .{})
    else
        try std.json.Stringify.valueAlloc(arena, .{ .filePath = file }, .{});
    try self.core.broadcast(try notification(arena, "at_mentioned", params));
    return true;
}

/// A JSON-RPC notification of `method` with the JSON text `params`.
fn notification(arena: Allocator, method: []const u8, params: []const u8) Allocator.Error![]u8 {
    return arena.print("{{\"jsonrpc\":\"2.0\",\"method\":\"{s}\",\"params\":{s}}}", .{ method, params });
}

/// Writes the lock file of the port, naming the project's folder; nothing
/// where there is no folder for it or it cannot be written.
fn writeLock(self: *ClaudeIde, fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    const dir = self.config_dir orelse return;
    const gpa = self.core.gpa;
    const root = if (fr.projects.current) |*p| p.root else "";
    const new_root = try gpa.dupe(u8, root);
    gpa.free(self.lock_root);
    self.lock_root = new_root;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const folders: []const []const u8 = if (root.len == 0) &.{} else &.{root};
    const body = try std.json.Stringify.valueAlloc(arena, .{
        .pid = self.core.pid,
        .workspaceFolders = folders,
        .ideName = ide_name,
        .transport = "ws",
        .authToken = &self.core.token,
    }, .{});
    const ide_dir = try std.Io.Dir.path.join(arena, &.{ dir, "ide" });
    const file = try std.Io.Dir.path.join(arena, &.{ ide_dir, try arena.print("{d}.lock", .{self.port()}) });
    std.Io.Dir.cwd().createDirPath(io, ide_dir) catch return;
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = body }) catch return;
    if (self.lock_path != null) return;
    self.lock_path = try gpa.dupe(u8, file);
    if (self.running) |r| try stale_locks.remove(gpa, io, ide_dir, std.Io.Dir.path.basename(file), ide_name, r);
}

/// Forgets the endpoint and its lock file, which another interface has now
/// (#787).
pub fn letGo(self: *ClaudeIde) void {
    self.core.endpoint = null;
    self.removeLock(null);
}

fn removeLock(self: *ClaudeIde, io: ?Io) void {
    const p = self.lock_path orelse return;
    if (io) |v| std.Io.Dir.cwd().deleteFile(v, p) catch {};
    self.core.gpa.free(p);
    self.lock_path = null;
}

test {
    _ = @import("_test/ClaudeIde.zig");
    _ = stale_locks;
}
