//! RIPTIDE's MCP server and Claude Code's `ide` server as data (#787):
//! their endpoints go over as they are (`running.zig`), and their clients
//! notice nothing. A call that waits is handled again, and asks its
//! question again; the lock file stays, and names the same port.

const std = @import("std");
const ClaudeIde = @import("../agents/ClaudeIde.zig");
const Frame = @import("../Frame.zig");
const McpServer = @import("../agents/Mcp.zig");
const Proposals = @import("../agents/Proposals.zig");
const running = @import("running.zig");

const Allocator = std.mem.Allocator;

pub const Client = struct { conn: u32 = 0, legacy: ?usize = null };
pub const Call = struct { conn: u32 = 0, body: []const u8 = "", serial: u64 = 0, tries: u32 = 0 };

/// `agents.Mcp`.
pub const Mcp = struct {
    endpoint: usize = 0,
    failed: bool = false,
    name: []const u8 = "",
    token: []const u8 = "",
    clients: []const Client = &.{},
    waiting: []const Call = &.{},
    next_serial: u64 = 1,

    fn take(giver: *running.Giver, m: *const McpServer) Allocator.Error!Mcp {
        const clients = try giver.arena.alloc(Client, m.sessions.items.len);
        for (clients, m.sessions.items) |*to, s| to.* = .{ .conn = s.conn, .legacy = s.server.legacy };
        const waiting = try giver.arena.alloc(Call, m.waiting.items.len);
        for (waiting, m.waiting.items) |*to, w| to.* = .{ .conn = w.conn, .body = w.body, .serial = w.serial, .tries = w.tries };
        const number = try giver.endpoint(m.endpoint);
        return .{
            .endpoint = number,
            .failed = m.failed,
            .name = m.name(),
            .token = if (number != 0) &m.token else "",
            .clients = clients,
            .waiting = waiting,
            .next_serial = m.next_serial,
        };
    }

    fn put(self: *const Mcp, taker: *running.Taker, m: *McpServer) running.Error!void {
        m.endpoint = try taker.endpoint(self.endpoint);
        m.failed = self.failed;
        if (self.name.len > m.name_buf.len) return error.BadSaved;
        @memcpy(m.name_buf[0..self.name.len], self.name);
        m.name_len = self.name.len;
        if (self.endpoint != 0) {
            if (self.token.len != m.token.len) return error.BadSaved;
            @memcpy(&m.token, self.token);
        }
        for (self.clients) |c| {
            if (c.legacy) |l| if (l >= @TypeOf(m.sessions.items[0].server).legacy_versions.len) return error.BadSaved;
            (try m.session(c.conn)).server.legacy = c.legacy;
        }
        try m.waiting.ensureUnusedCapacity(m.gpa, self.waiting.len);
        for (self.waiting) |w| m.waiting.appendAssumeCapacity(.{ .conn = w.conn, .body = try m.gpa.dupe(u8, w.body), .serial = w.serial, .tries = w.tries });
        m.next_serial = self.next_serial;
    }
};

/// `Proposals.Proposal`; its lines are made again.
pub const Proposal = struct {
    name: []const u8 = "",
    serial: u64 = 0,
    path: []const u8 = "",
    before: []const u8 = "",
    after: []const u8 = "",
    hunks: []const Proposals.Choice = &.{},
    tab: u64 = 0,
    over: u64 = 0,
    from: u64 = 0,
    outcome: ?Proposals.Outcome = null,
};

/// `agents.ClaudeIde`.
pub const Claude = struct {
    core: Mcp = .{},
    lock_path: ?[]const u8 = null,
    lock_root: []const u8 = "",
    latest: ?[]const u8 = null,
    clients: usize = 0,
    proposals: []const Proposal = &.{},

    fn take(giver: *running.Giver, c: *const ClaudeIde) Allocator.Error!Claude {
        const list = try giver.arena.alloc(Proposal, c.proposals.list.items.len);
        for (list, c.proposals.list.items) |*to, p| to.* = .{ .name = p.name, .serial = p.serial, .path = p.path, .before = p.before, .after = p.after, .hunks = p.hunks, .tab = p.tab, .over = p.over, .from = p.from, .outcome = p.outcome };
        return .{ .core = try .take(giver, &c.core), .lock_path = c.lock_path, .lock_root = c.lock_root, .latest = c.latest, .clients = c.clients, .proposals = list };
    }

    fn put(self: *const Claude, taker: *running.Taker, c: *ClaudeIde) running.Error!void {
        const gpa = c.core.gpa;
        try self.core.put(taker, &c.core);
        if (self.lock_path) |p| c.lock_path = try gpa.dupe(u8, p);
        c.lock_root = try gpa.dupe(u8, self.lock_root);
        if (self.latest) |l| c.latest = try gpa.dupe(u8, l);
        c.clients = self.clients;
        for (self.proposals) |x| {
            const p = try c.proposals.add(x.name, x.serial, x.path, x.before, x.after);
            if (p.hunks.len != x.hunks.len) return error.BadSaved;
            @memcpy(p.hunks, x.hunks);
            p.tab = x.tab;
            p.over = x.over;
            p.from = x.from;
            p.outcome = if (x.outcome) |o| switch (o) {
                .saved => |s| .{ .saved = try p.arena.allocator().dupe(u8, s) },
                .rejected => .rejected,
                .failed => |s| .{ .failed = try p.arena.allocator().dupe(u8, s) },
            } else null;
        }
    }
};

pub const Saved = struct {
    mcp: Mcp = .{},
    claude: Claude = .{},

    pub fn take(giver: *running.Giver, fr: *const Frame) Allocator.Error!Saved {
        return .{ .mcp = try .take(giver, &fr.mcp), .claude = try .take(giver, &fr.claude_ide) };
    }

    pub fn put(self: *const Saved, taker: *running.Taker, fr: *Frame) running.Error!void {
        try self.mcp.put(taker, &fr.mcp);
        try self.claude.put(taker, &fr.claude_ide);
    }
};
