//! Continue Agent Session (#581; "Session List" of the Agent Client
//! Protocol, schema 1.39.1): an agent's sessions in the project's folder,
//! those begun outside RIPTIDE included, in the lister, the last used
//! first; the one chosen is taken up in an Agent tab, as a tab's last
//! session is (`again.zig`). The agent is started for the list alone, and
//! ended once it gave it, or with the lister.

const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const Agents = @import("Agents.zig");
const Connection = @import("Connection.zig");
const commands = @import("commands.zig");
const files = @import("files.zig");
const terminals = @import("terminals.zig");

const Allocator = std.mem.Allocator;
const Client = rstd.acp.Client;
const Item = ui.commands.Item;
const Session = rstd.acp.sessions.Session;

/// The lister's tags for the agents to choose from, and for the sessions.
pub const agents_tag = "acp_session_agents";
pub const sessions_tag = "acp_sessions";

/// The most pages asked for, so that an agent whose pages never end is not
/// asked for ever.
pub const max_pages = 50;

/// What a connection started for the list has of it; in its `info_arena`.
pub const Listing = struct {
    found: std.ArrayList(Session) = .empty,
    pages: usize = 0,
    /// Whether the list is whole.
    done: bool = false,
};

/// The agent asked for its sessions.
pub const Asking = struct {
    /// Its name; in `gpa`.
    name: []u8 = "",
    conn: ?*Connection = null,
    /// Why it could not start; in `gpa`.
    failed: []u8 = "",

    pub fn end(self: *Asking, gpa: Allocator) void {
        if (self.conn) |c| {
            // it has nothing of the user's to finish
            if (!c.listing.?.done) c.process.stop();
            c.finish();
        }
        gpa.free(self.name);
        gpa.free(self.failed);
        self.* = .{};
    }
};

/// Asks the agent of `c` for the page `cursor`, or the first.
fn ask(c: *Connection, cursor: ?[]const u8) Allocator.Error!void {
    try c.send(try c.client.listSessions(c.gpa, c.cwd, cursor));
}

/// The agent of `c` started: asked for its sessions, where it lists them
/// and can take one up.
pub fn started(c: *Connection) Allocator.Error!void {
    const a = &c.agent;
    if (!a.list_sessions) return fail(c, "The agent does not list its sessions.");
    if (!a.load_session and !a.resume_session) return fail(c, "The agent cannot continue a session.");
    return ask(c, null);
}

/// A page of the sessions came: those of the folder kept, and the next
/// page asked for.
pub fn took(c: *Connection, page: rstd.acp.sessions.Page) Allocator.Error!void {
    const l = if (c.listing) |*l| l else return;
    const a = c.info_arena.allocator();
    for (page.sessions) |s| {
        // a session belongs to its folder, whatever the agent gives
        if (!files.sameFolder(s.cwd, c.cwd)) continue;
        try l.found.append(a, .{ .id = try a.dupe(u8, s.id), .cwd = c.cwd, .title = try a.dupe(u8, s.title), .updated = s.updated });
    }
    l.pages += 1;
    if (page.next) |n| if (l.pages < max_pages) return ask(c, n);
    whole(c, l);
}

/// The list could not be had, or not all of it: what came is kept.
pub fn failed(c: *Connection, code: i64, message: []const u8) Allocator.Error!void {
    const l = if (c.listing) |*l| l else return;
    if (l.pages != 0) return whole(c, l);
    if (code == Client.auth_required) return fail(c, "The agent wants a login first: start a new session to log in.");
    var buf: [256]u8 = undefined;
    return fail(c, std.mem.print(&buf, "The agent gave no sessions: {s}", .{message[0..@min(message.len, 200)]}) catch message);
}

fn whole(c: *Connection, l: *Listing) void {
    std.mem.sort(Session, l.found.items, {}, newer);
    l.done = true;
    c.state = .ready;
    c.process.closeInput();
}

fn fail(c: *Connection, why: []const u8) Allocator.Error!void {
    try c.setNotice(why);
    c.state = .ended;
    c.process.stop();
}

/// The last used first, those of no known time after them.
fn newer(_: void, a: Session, b: Session) bool {
    return (a.updated orelse std.math.minInt(i64)) > (b.updated orelse std.math.minInt(i64));
}

/// Continue Agent Session: `string` empty lists the agents, or the
/// sessions of the only one; an agent's name lists its sessions; and a
/// `choice` takes one up.
pub fn run(fr: *Frame, string: []const u8, opener: ui.core.Key, arena: Allocator) Allocator.Error!void {
    if (std.mem.findScalar(u8, string, '\n')) |i| {
        var parts = std.mem.splitScalar(u8, string[i + 1 ..], '\n');
        const id = parts.first();
        // a row that says something is no session
        if (id.len == 0) return;
        return take(fr, string[0..i], .{ .id = id, .title = parts.rest() });
    }
    const all = try fr.acp.profiles.all(arena);
    if (string.len == 0 and all.len != 1) return list(fr, agents_tag, opener);
    const name = if (string.len == 0) all[0].name else string;
    const gpa = fr.acp.gpa;
    const asking = &fr.acp.asking_sessions;
    asking.end(gpa);
    asking.name = try gpa.dupe(u8, name);
    switch (try fr.acp.connect(fr, arena, name, .list)) {
        .conn => |c| {
            c.listing = .{};
            asking.conn = c;
        },
        .why => |w| asking.failed = try gpa.dupe(u8, w),
    }
    list(fr, sessions_tag, opener);
}

fn list(fr: *Frame, tag: []const u8, opener: ui.core.Key) void {
    fr.lister.openItems(tag, opener);
    fr.panel_frame.menu_bar.leave();
}

/// The string of a row of the agent `name` for the session `s`.
fn choice(arena: Allocator, name: []const u8, s: Session) Allocator.Error![]const u8 {
    return arena.print("{s}\n{s}\n{s}", .{ name, s.id, s.title });
}

/// Shows the tab that has the session, or takes it up in a new one.
fn take(fr: *Frame, name: []const u8, session: Agents.Last) Allocator.Error!void {
    for (fr.acp.tabs.items) |*t| {
        const c = t.conn orelse continue;
        const tab = fr.tree.tabFromId(t.tab) orelse continue;
        if (c.state != .ready or !std.mem.eql(u8, c.session.id, session.id) or !std.mem.eql(u8, tab.expr, name)) continue;
        fr.tree.focusTab(tab.panel, tab);
        fr.tree.focusPanel(tab.panel);
        return;
    }
    try commands.openTab(fr, name, session);
}

/// Handles what the agent asked sent; ends it with the lister. Whether
/// anything changed.
pub fn poll(fr: *Frame, asking: *Asking) Allocator.Error!bool {
    if (asking.name.len == 0) return false;
    if (!fr.lister.open or !std.mem.eql(u8, fr.lister.filter_tag, sessions_tag)) {
        asking.end(fr.acp.gpa);
        return true;
    }
    return if (asking.conn) |c| c.poll() else false;
}

/// The agents, or the sessions, as the lister's items.
pub fn items(fr: *Frame, tag: []const u8, arena: Allocator) Allocator.Error![]const Item {
    var out: std.ArrayList(Item) = .empty;
    if (std.mem.eql(u8, tag, agents_tag)) {
        for (try fr.acp.profiles.all(arena)) |p| try out.append(arena, .{ .name = p.name, .detail = p.command, .command = "continue_agent_session", .string = p.name });
        return out.items;
    }
    const asking = &fr.acp.asking_sessions;
    if (try note(asking, arena)) |text| {
        try out.append(arena, .{ .name = text, .command = "continue_agent_session", .string = "\n" });
        return out.items;
    }
    const c = asking.conn orelse return &.{};
    const now = std.Io.Clock.real.now(c.io).toSeconds();
    for (c.listing.?.found.items) |s| {
        // an ID with a line break is none this can carry
        if (std.mem.findScalar(u8, s.id, '\n') != null) continue;
        const when = if (s.updated) |t| try age(arena, now, t) else "";
        try out.append(arena, .{
            .name = if (s.title.len != 0) try terminals.plain(arena, s.title) else try arena.print("Session {s}", .{try terminals.plain(arena, s.id)}),
            .detail = when,
            .command = "continue_agent_session",
            .string = try choice(arena, asking.name, s),
        });
    }
    return out.items;
}

/// What is said in place of the sessions, if anything.
fn note(asking: *const Asking, arena: Allocator) Allocator.Error!?[]const u8 {
    if (asking.failed.len != 0) return asking.failed;
    const c = asking.conn orelse return null;
    if (c.listing.?.done) return if (c.listing.?.found.items.len == 0) try arena.print("{s} has no session in the project's folder.", .{asking.name}) else null;
    if (c.state != .ended) return try arena.print("Asking {s} for its sessions...", .{asking.name});
    return if (c.notice.len != 0) try terminals.plain(arena, c.notice) else "The agent ended before it gave its sessions.";
}

/// How long before `now` the time `t` was, in the largest unit that fits;
/// its date once that is over a month.
pub fn age(arena: Allocator, now: i64, t: i64) Allocator.Error![]const u8 {
    const past = now -| t;
    if (past < 60) return "just now";
    for ([_]struct { i64, i64, []const u8 }{ .{ 3600, 60, "minute" }, .{ 86400, 3600, "hour" }, .{ 31 * 86400, 86400, "day" } }) |u| {
        if (past >= u[0]) continue;
        const n = @divFloor(past, u[1]);
        return arena.print("{d} {s}{s} ago", .{ n, u[2], if (n == 1) "" else "s" });
    }
    const day = (std.time.epoch.EpochSeconds{ .secs = @intCast(@max(0, t)) }).getEpochDay().calculateYearDay();
    const md = day.calculateMonthDay();
    return arena.print("{d}-{d:0>2}-{d:0>2}", .{ day.year, md.month.numeric(), md.day_index + 1 });
}

test {
    _ = @import("_test/sessions.zig");
}
