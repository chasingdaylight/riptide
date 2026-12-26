//! The agents of the Agent tabs as data (#787): their processes go over as
//! they are (`running.zig`), with the session as it is shown, the turn that
//! runs and what either side asked and was not answered; RIPTIDE's question
//! about one is asked again. The Markdown of the messages is read again. An
//! agent started only to list its sessions is ended with the old state.

const std = @import("std");
const rstd = @import("rstd");
const agents = @import("../agents/__root__.zig");
const own = @import("own.zig").own;
const running = @import("running.zig");
const Connection = agents.acp.Connection;
const Frame = @import("../Frame.zig");
const Process = @import("../../project/Process.zig");
const Proposals = @import("../agents/Proposals.zig");

const Agents = @FieldType(Frame, "acp");
const Allocator = std.mem.Allocator;
const Id = rstd.lsp.jsonrpc.Id;
const acp = rstd.acp;
const types = acp.types;

/// Of a list's items.
fn Item(comptime T: type, comptime field: []const u8) type {
    return std.meta.Child(@FieldType(@FieldType(T, field), "items"));
}
fn Value(comptime field: []const u8) type {
    return @FieldType(Item(acp.Session, field), "value");
}

pub const Message = struct { role: acp.Session.Role = .user, id: []const u8 = "", text: []const u8 = "" };
pub const Tool = struct {
    id: []const u8 = "",
    title: []const u8 = "",
    kind: types.ToolKind = .other,
    status: types.ToolStatus = .pending,
    content: []const types.ToolContent = &.{},
    locations: []const types.Location = &.{},
    canceled: bool = false,
};
pub const Asked = struct { id: Id = .{ .number = 0 }, tool: []const u8 = "", options: []const types.PermissionOption = &.{} };

/// `rstd.acp.Session`.
pub const Session = struct {
    id: []const u8 = "",
    entries: []const acp.Session.Entry = &.{},
    messages: []const Message = &.{},
    tools: []const Tool = &.{},
    notices: []const Value("notices") = &.{},
    plans: []const Value("plans") = &.{},
    commands: @FieldType(acp.Session, "commands") = &.{},
    title: []const u8 = "",
    usage: @FieldType(acp.Session, "usage") = null,
    options: []const acp.options.Option = &.{},
    modes: bool = false,
    asked: []const Asked = &.{},
    running: bool = false,
    canceling: bool = false,
    last_stop: ?types.StopReason = null,
    version: u64 = 0,

    fn take(arena: Allocator, s: *const acp.Session) Allocator.Error!Session {
        const messages = try arena.alloc(Message, s.messages.items.len);
        for (messages, s.messages.items) |*to, m| to.* = .{ .role = m.role, .id = m.id, .text = m.text.items };
        const tools = try arena.alloc(Tool, s.tools.items.len);
        for (tools, s.tools.items) |*to, t| to.* = .{ .id = t.id, .title = t.title, .kind = t.kind, .status = t.status, .content = t.content, .locations = t.locations, .canceled = t.canceled };
        const notices = try arena.alloc(Value("notices"), s.notices.items.len);
        for (notices, s.notices.items) |*to, n| to.* = n.value;
        const plans = try arena.alloc(Value("plans"), s.plans.items.len);
        for (plans, s.plans.items) |*to, p| to.* = p.value;
        const asked = try arena.alloc(Asked, s.asked.items.len);
        for (asked, s.asked.items) |*to, a| to.* = .{ .id = a.id, .tool = a.tool, .options = a.options };
        return .{
            .id = s.id,
            .entries = s.entries.items,
            .messages = messages,
            .tools = tools,
            .notices = notices,
            .plans = plans,
            .commands = s.commands,
            .title = s.title,
            .usage = s.usage,
            .options = s.options,
            .modes = s.modes,
            .asked = asked,
            .running = s.running,
            .canceling = s.canceling,
            .last_stop = s.last_stop,
            .version = s.version,
        };
    }

    fn put(self: *const Session, s: *acp.Session) running.Error!void {
        const gpa = s.gpa;
        try s.setId(self.id);
        for (self.entries) |e| switch (e) {
            .message => |i| if (i >= self.messages.len) return error.BadSaved,
            .tool => |i| if (i >= self.tools.len) return error.BadSaved,
            .notice => |i| if (i >= self.notices.len) return error.BadSaved,
        };
        try s.entries.appendSlice(gpa, self.entries);
        try s.messages.ensureUnusedCapacity(gpa, self.messages.len);
        for (self.messages) |m| {
            s.messages.appendAssumeCapacity(.{ .role = m.role, .id = try gpa.dupe(u8, m.id) });
            try s.messages.items[s.messages.items.len - 1].text.appendSlice(gpa, m.text);
        }
        for (self.tools) |t| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            errdefer arena.deinit();
            const x = try own(arena.allocator(), t);
            try s.tools.append(gpa, .{ .arena = arena, .id = x.id, .title = x.title, .kind = x.kind, .status = x.status, .content = x.content, .locations = x.locations, .canceled = x.canceled });
        }
        for (self.notices) |n| try keep(gpa, &s.notices, n);
        for (self.plans) |p| try keep(gpa, &s.plans, p);
        s.commands = try own(s.commands_arena.allocator(), self.commands);
        // the agent's words make the title, the usage and the options as they came
        try s.apply(.{ .title = self.title });
        if (self.usage) |u| try s.apply(.{ .usage = u });
        try s.setOptions(self.options);
        s.modes = self.modes;
        for (self.asked) |a| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            errdefer arena.deinit();
            const x = try own(arena.allocator(), a);
            try s.asked.append(gpa, .{ .arena = arena, .id = x.id, .tool = x.tool, .options = x.options });
        }
        s.running = self.running;
        s.canceling = self.canceling;
        s.last_stop = self.last_stop;
        s.version = self.version;
    }

    fn keep(gpa: Allocator, list: anytype, value: anytype) Allocator.Error!void {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const x = try own(arena.allocator(), value);
        try list.append(gpa, .{ .arena = arena, .value = x });
    }
};

/// A request of RIPTIDE's not answered.
pub const Pending = struct { id: i64 = 0, asked: acp.Client.Asked = .initialize, session: []const u8 = "", mode: []const u8 = "" };
pub const FileAsk = struct { id: Id = .{ .number = 0 }, write: bool = false, path: []const u8 = "", line: ?u32 = null, limit: ?u32 = null, content: []const u8 = "", serial: u64 = 0 };
pub const TermAsk = struct { id: Id = .{ .number = 0 }, serial: u64 = 0, what: @FieldType(Connection.TermAsk, "what") = .{ .create = .{ .command = "", .args = &.{}, .env = &.{}, .cwd = null, .limit = null } } };
pub const Term = struct { id: []const u8 = "", tab: u64 = 0, limit: ?u64 = null, released: bool = false };

/// `Connection`.
pub const Conn = struct {
    process: usize = 0,
    /// What came of a message whose rest is still to come.
    unread: []const u8 = "",
    skipping: bool = false,
    next_id: i64 = 1,
    pending: []const Pending = &.{},
    session: Session = .{},
    log: []const u8 = "",
    state: Connection.State = .starting,
    agent: types.Agent = .{ .version = 0 },
    notice: []const u8 = "",
    end: ?Process.End = null,
    cwd: []const u8 = "",
    again: []const u8 = "",
    again_title: []const u8 = "",
    servers: []const types.McpServer = &.{},
    argv: []const []const u8 = &.{},
    term_login: ?Connection.TermLogin = null,
    files: []const FileAsk = &.{},
    next_serial: u64 = 1,
    term_asks: []const TermAsk = &.{},
    terminals: []const Term = &.{},
    next_terminal: u64 = 1,
    commands_allowed: bool = false,

    fn take(giver: *running.Giver, c: *const Connection) Allocator.Error!Conn {
        const arena = giver.arena;
        const pending = try arena.alloc(Pending, c.client.pending.items.len);
        for (pending, c.client.pending.items) |*to, p| to.* = .{ .id = p.id, .asked = p.asked, .session = p.session, .mode = p.mode };
        const files = try arena.alloc(FileAsk, c.files.items.len);
        for (files, c.files.items) |*to, f| to.* = .{ .id = f.id, .write = f.write, .path = f.path, .line = f.line, .limit = f.limit, .content = f.content, .serial = f.serial };
        const asks = try arena.alloc(TermAsk, c.term_asks.items.len);
        for (asks, c.term_asks.items) |*to, t| to.* = .{ .id = t.id, .serial = t.serial, .what = t.what };
        const terms = try arena.alloc(Term, c.terminals.items.len);
        for (terms, c.terminals.items) |*to, t| to.* = .{ .id = t.id, .tab = t.tab, .limit = t.limit, .released = t.released };
        return .{
            .process = try giver.process(c.process),
            .unread = c.lines.pending.items[c.lines.start..],
            .skipping = c.lines.skipping,
            .next_id = c.client.next_id,
            .pending = pending,
            .session = try .take(arena, &c.session),
            .log = c.log.items,
            .state = c.state,
            .agent = c.agent,
            .notice = c.notice,
            .end = c.end,
            .cwd = c.cwd,
            .again = c.again,
            .again_title = c.again_title,
            .servers = c.servers,
            .argv = c.argv,
            .term_login = c.term_login,
            .files = files,
            .next_serial = c.next_serial,
            .term_asks = asks,
            .terminals = terms,
            .next_terminal = c.next_terminal,
            .commands_allowed = c.commands_allowed,
        };
    }

    fn put(self: *const Conn, c: *Connection) running.Error!void {
        const gpa = c.gpa;
        try c.lines.feed(gpa, self.unread);
        c.lines.skipping = self.skipping;
        c.client.next_id = self.next_id;
        for (self.pending) |p| {
            const session = try gpa.dupe(u8, p.session);
            errdefer gpa.free(session);
            const mode = try gpa.dupe(u8, p.mode);
            errdefer gpa.free(mode);
            try c.client.pending.append(gpa, .{ .id = p.id, .asked = p.asked, .session = session, .mode = mode });
        }
        try self.session.put(&c.session);
        try c.log.appendSlice(gpa, self.log);
        c.state = self.state;
        const info = c.info_arena.allocator();
        c.agent = try own(info, self.agent);
        c.end = try own(info, self.end);
        const a = c.servers_arena.allocator();
        c.servers = try own(a, self.servers);
        c.argv = try own(a, self.argv);
        c.notice = try gpa.dupe(u8, self.notice);
        c.cwd = try gpa.dupe(u8, self.cwd);
        c.again = try gpa.dupe(u8, self.again);
        c.again_title = try gpa.dupe(u8, self.again_title);
        if (self.term_login) |l| if (l.method >= self.agent.auth_methods.len) return error.BadSaved;
        c.term_login = self.term_login;
        for (self.files) |f| {
            c.next_serial = f.serial;
            try c.addAsk(f.id, f.write, f.path, f.line, f.limit, f.content);
        }
        for (self.term_asks) |t| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            errdefer arena.deinit();
            const x = try own(arena.allocator(), t);
            try c.term_asks.append(gpa, .{ .arena = arena, .id = x.id, .serial = x.serial, .what = x.what });
        }
        try c.terminals.ensureUnusedCapacity(gpa, self.terminals.len);
        for (self.terminals) |t| c.terminals.appendAssumeCapacity(.{ .id = try gpa.dupe(u8, t.id), .tab = t.tab, .limit = t.limit, .released = t.released });
        c.next_serial = self.next_serial;
        c.next_terminal = self.next_terminal;
        c.commands_allowed = self.commands_allowed;
    }
};

pub const Attachment = struct { path: []const u8 = "", lines: ?[2]u64 = null, png: []const u8 = "", number: usize = 0, note: []const u8 = "" };

/// What was chosen for the hunks of an edit (`Diffs`): content `index` of
/// the tool call `tool`, for the permission request `ask`.
pub const Hunks = struct { tool: []const u8 = "", index: usize = 0, ask: u64 = 0, list: []const Proposals.Choice = &.{} };

/// `Agents.Tab`.
pub const Tab = struct {
    tab: u64 = 0,
    conn: ?Conn = null,
    failed: []const u8 = "",
    attachments: []const Attachment = &.{},
    hunks: []const Hunks = &.{},
};

pub const Saved = struct {
    tabs: []const Tab = &.{},
    next_base: u64 = 1,
    last_tab: u64 = 0,
    choosing: []const u8 = "",

    pub fn take(giver: *running.Giver, a: *const Agents) Allocator.Error!Saved {
        const arena = giver.arena;
        const tabs = try arena.alloc(Tab, a.tabs.items.len);
        for (tabs, a.tabs.items) |*to, *t| {
            const list = try arena.alloc(Attachment, t.attachments.items.items.len);
            for (list, t.attachments.items.items) |*d, x| d.* = .{ .path = x.path, .lines = x.lines, .png = x.png, .number = x.number, .note = x.note };
            const hunks = try arena.alloc(Hunks, t.diffs.list.items.len);
            for (hunks, t.diffs.list.items) |*d, e| d.* = .{ .tool = e.tool, .index = e.index, .ask = e.ask, .list = e.hunks };
            to.* = .{ .tab = t.tab, .conn = if (t.conn) |c| try .take(giver, c) else null, .failed = t.failed, .attachments = list, .hunks = hunks };
        }
        return .{ .tabs = tabs, .next_base = a.next_base, .last_tab = a.last_tab, .choosing = a.choosing };
    }

    pub fn put(self: *const Saved, taker: *running.Taker, a: *Agents) running.Error!void {
        const gpa = a.gpa;
        for (self.tabs) |*x| {
            if (a.of(x.tab) != null) return error.BadSaved;
            const t = try a.entry(x.tab);
            t.failed = try gpa.dupe(u8, x.failed);
            const list = &t.attachments.items;
            try list.ensureUnusedCapacity(gpa, x.attachments.len);
            for (x.attachments) |d| {
                list.appendAssumeCapacity(.{ .path = &.{}, .lines = d.lines, .number = d.number });
                const to = &list.items[list.items.len - 1];
                to.path = try gpa.dupe(u8, d.path);
                to.png = try gpa.dupe(u8, d.png);
                to.note = try gpa.dupe(u8, d.note);
            }
            const saved = if (x.conn) |*c| c else continue;
            const c: *Connection = try .adopt(gpa, taker.io, try taker.process(saved.process));
            t.conn = c;
            try saved.put(c);
            for (x.hunks) |h| try putHunks(t, &c.session, h);
        }
        a.next_base = self.next_base;
        a.last_tab = self.last_tab;
        a.choosing = try gpa.dupe(u8, self.choosing);
    }

    /// The diff is made again from the tool call's content.
    fn putHunks(t: *@import("../agents/acp/Agents.zig").Tab, s: *acp.Session, h: Hunks) running.Error!void {
        const tool = s.tool(h.tool) orelse return;
        if (h.index >= tool.content.len) return;
        const d = switch (tool.content[h.index]) {
            .diff => |d| d,
            else => return,
        };
        const to = try t.diffs.choices(h.tool, h.index, d, null);
        if (to.len != h.list.len) return;
        @memcpy(to, h.list);
        t.diffs.setAsk(h.tool, h.index, h.ask);
    }
};
