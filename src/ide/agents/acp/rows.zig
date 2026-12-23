//! The Agent view's rows (#467), made from an agent's session: the
//! heading, the agent's options, what the agent said of itself, its log, the login, the
//! transcript (the user's prompts, the agent's messages and thoughts as
//! wrapped lines, each tool call with its content, locations, diff and
//! permission request), the plan, the turn's state and the prompt. The agent's
//! messages, thoughts and plans are Markdown (`markdown.zig`; #524).

const std = @import("std");
const rstd = @import("rstd");
const Connection = @import("Connection.zig");
const Diffs = @import("Diffs.zig");
const md = @import("markdown.zig");
const options_mod = @import("options.zig");
const slash = @import("slash.zig");

const Allocator = std.mem.Allocator;
const Session = rstd.acp.Session;
const types = rstd.acp.types;

pub const Row = union(enum) {
    heading,
    /// The agent's options (#537) from this one, `options.per_row` of them.
    settings: usize,
    notice: []const u8,
    log: []const u8,
    /// A login method of the agent's, by index.
    login: usize,
    /// The tab's last session (#536), to continue, by its title.
    again: []const u8,
    /// A Start button for an agent, by its name.
    start: []const u8,
    gap,
    /// A line of the user's prompt.
    text: []const u8,
    /// A line of the agent's Markdown: of a thought where `thought` gives its
    /// message, `fold` on a folded one's line, which a click unfolds.
    md: struct { line: md.Line, thought: ?usize = null, fold: bool = false },
    tool: usize,
    tool_text: struct { tool: usize, line: []const u8 },
    location: struct { tool: usize, index: usize },
    /// A diff's first row, with its file and Accept and Reject.
    diff_top: struct { tool: usize, content: usize },
    diff_line: struct { tool: usize, content: usize, line: usize },
    /// A command's terminal, by its index in `Shown.terminals`.
    terminal: usize,
    /// The permission request's buttons.
    options: usize,
    /// A notice of the agent's (#538), by index.
    said: usize,
    /// A plan's heading, by its index, and its entries or its Markdown.
    plan_heading: usize,
    plan: struct { plan: usize, entry: usize },
    /// A slash command the prompt may mean (`slash.zig`), by index.
    command: usize,
    /// The turn's state at the end: working, canceling, or how it ended.
    turn,
    /// An attachment of the prompt (#539), by index.
    attachment: usize,
    prompt,
};

/// Breaks a line to the view's width, in the code font where `code`.
pub const Wrap = struct {
    ctx: ?*anyopaque = null,
    func: *const fn (ctx: ?*anyopaque, arena: Allocator, line: []const u8, code: bool) Allocator.Error![]const []const u8,

    /// Where the lines of Markdown are kept, what they are measured with,
    /// and the colors of their code.
    texts: ?*md.Cache = null,
    look: u64 = 0,
    measure: md.Measure = .{},
    colorer: ?md.Colorer = null,

    /// The lines of the Markdown `source`, the text `key`.
    fn markdown(self: Wrap, arena: Allocator, key: u64, source: []const u8) Allocator.Error![]const md.Line {
        const cache = self.texts orelse return md.lines(arena, source, self.measure, self.colorer);
        return cache.get(key, source, self.look, self.measure, self.colorer);
    }

    fn lines(self: Wrap, arena: Allocator, line: []const u8, code: bool) Allocator.Error![]const []const u8 {
        return self.func(self.ctx, arena, line, code);
    }
};

/// A command the agent ran, for the tool calls that name its terminal:
/// its tab, how it stands, and the end of its output.
pub const Terminal = struct {
    id: []const u8,
    tab: u64,
    command: []const u8,
    state: []const u8,
    lines: []const []const u8,
};

/// What the rows show besides the session.
pub const Shown = struct {
    /// The agents a tab without one may start.
    agents: []const []const u8 = &.{},
    /// The title of the tab's last session, where it has one to continue.
    last: ?[]const u8 = null,
    /// Why the agent could not start.
    failed: []const u8 = "",
    show_log: bool = false,
    /// The thoughts unfolded, by their message's index.
    unfolded: []const usize = &.{},
    /// How many attachments the prompt carries.
    attachments: usize = 0,
    /// The prompt's text, for the slash commands it may mean.
    prompt: []const u8 = "",
    terminals: []const Terminal = &.{},
};

/// The plans' texts are kept by keys after every message's.
const plan_key = 1 << 32;

/// The most lines of the log shown.
pub const log_lines = 200;

/// The rows of `c` (null before an agent starts), in `arena`.
pub fn build(arena: Allocator, c: ?*Connection, diffs: *Diffs, wrap: Wrap, shown: Shown) Allocator.Error![]const Row {
    var out: std.ArrayList(Row) = .empty;
    try out.append(arena, .heading);
    if (shown.failed.len != 0) try out.append(arena, .{ .notice = shown.failed });
    const conn = c orelse {
        if (shown.last) |t| try out.append(arena, .{ .again = t });
        for (shown.agents) |a| try out.append(arena, .{ .start = a });
        return out.items;
    };
    if (conn.state == .ready) {
        var i: usize = 0;
        while (i < conn.session.options.len) : (i += options_mod.per_row) try out.append(arena, .{ .settings = i });
    }
    if (conn.notice.len != 0) try out.append(arena, .{ .notice = conn.notice });
    if (shown.show_log) try logRows(arena, &out, conn.log.items);
    if (conn.state == .logging_in) for (conn.agent.auth_methods, 0..) |_, i| try out.append(arena, .{ .login = i });
    const s = &conn.session;
    for (s.entries.items) |e| switch (e) {
        .message => |i| try messageRows(arena, &out, s, i, wrap, contains(shown.unfolded, i)),
        .tool => |i| try toolRows(arena, &out, s, i, diffs, wrap, shown.terminals),
        .notice => |i| {
            try out.append(arena, .gap);
            try out.append(arena, .{ .said = i });
        },
    };
    for (s.plans.items, 0..) |*p, i| try planRows(arena, &out, p.value, i, wrap);
    if (s.running or s.last_stop != null) try out.append(arena, .turn);
    if (conn.state == .ended) if (shown.last) |t| try out.append(arena, .{ .again = t });
    try out.append(arena, .gap);
    for (0..shown.attachments) |i| try out.append(arena, .{ .attachment = i });
    if (conn.state == .ready) for (try slash.matches(arena, s.commands, shown.prompt)) |i| try out.append(arena, .{ .command = i });
    try out.append(arena, .prompt);
    return out.items;
}

fn contains(list: []const usize, x: usize) bool {
    for (list) |y| if (y == x) return true;
    return false;
}

fn logRows(arena: Allocator, out: *std.ArrayList(Row), log: []const u8) Allocator.Error!void {
    var all: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, std.mem.trimEnd(u8, log, "\r\n"), '\n');
    while (it.next()) |l| try all.append(arena, std.mem.trimEnd(u8, l, "\r"));
    if (log.len == 0) return out.append(arena, .{ .log = "The agent wrote nothing to its standard error." });
    const from = all.items.len -| log_lines;
    for (all.items[from..]) |l| try out.append(arena, .{ .log = l });
}

fn planRows(arena: Allocator, out: *std.ArrayList(Row), p: rstd.acp.updates.Plan, i: usize, wrap: Wrap) Allocator.Error!void {
    switch (p.content) {
        .items => |list| {
            if (list.len == 0) return;
            try out.append(arena, .gap);
            try out.append(arena, .{ .plan_heading = i });
            for (0..list.len) |k| try out.append(arena, .{ .plan = .{ .plan = i, .entry = k } });
        },
        .markdown => |m| {
            try out.append(arena, .gap);
            try out.append(arena, .{ .plan_heading = i });
            for (try wrap.markdown(arena, plan_key + i, m.text)) |l| try out.append(arena, .{ .md = .{ .line = l } });
        },
    }
}

/// A message's lines: the user's as typed, the agent's as Markdown, a
/// thought folded to its first line unless `unfolded`.
fn messageRows(arena: Allocator, out: *std.ArrayList(Row), s: *const Session, i: usize, wrap: Wrap, unfolded: bool) Allocator.Error!void {
    const m = &s.messages.items[i];
    try out.append(arena, .gap);
    if (m.role == .user) {
        var it = std.mem.splitScalar(u8, std.mem.trimEnd(u8, m.text.items, "\r\n"), '\n');
        while (it.next()) |line| for (try wrap.lines(arena, std.mem.trimEnd(u8, line, "\r"), false)) |w| try out.append(arena, .{ .text = w });
        return;
    }
    const thought = if (m.role == .thought) i else null;
    const all = try wrap.markdown(arena, i, m.text.items);
    const folded = thought != null and !unfolded and all.len > 1;
    for (if (folded) all[0..1] else all) |l| try out.append(arena, .{ .md = .{ .line = l, .thought = thought, .fold = folded } });
}

fn toolRows(arena: Allocator, out: *std.ArrayList(Row), s: *const Session, i: usize, diffs: *Diffs, wrap: Wrap, terminals: []const Terminal) Allocator.Error!void {
    const t = &s.tools.items[i];
    try out.append(arena, .gap);
    try out.append(arena, .{ .tool = i });
    for (t.locations, 0..) |_, l| try out.append(arena, .{ .location = .{ .tool = i, .index = l } });
    for (t.content, 0..) |c, ci| switch (c) {
        .content => |b| {
            const text = switch (b) {
                .text => |x| x,
                .resource_link => |l| l.name,
                .resource => |r| r.text orelse r.uri,
                .image => "[image]",
                .audio => "[audio]",
                .other => continue,
            };
            var it = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\r\n"), '\n');
            while (it.next()) |line| for (try wrap.lines(arena, std.mem.trimEnd(u8, line, "\r"), true)) |w| try out.append(arena, .{ .tool_text = .{ .tool = i, .line = w } });
        },
        .diff => |d| {
            try out.append(arena, .{ .diff_top = .{ .tool = i, .content = ci } });
            const lines = try diffs.get(t.id, ci, d);
            for (0..lines.len) |l| try out.append(arena, .{ .diff_line = .{ .tool = i, .content = ci, .line = l } });
        },
        .terminal => |id| for (terminals, 0..) |x, k| {
            if (!std.mem.eql(u8, x.id, id)) continue;
            try out.append(arena, .{ .terminal = k });
            for (x.lines) |line| try out.append(arena, .{ .tool_text = .{ .tool = i, .line = line } });
            break;
        } else try out.append(arena, .{ .tool_text = .{ .tool = i, .line = try arena.print("Terminal {s}", .{id}) } }),
        .other => {},
    };
    if (s.askedAbout(t.id) != null) try out.append(arena, .{ .options = i });
}

/// The diff in tool call `tool`'s content `index`, if it is one.
pub fn diffOf(s: *const Session, tool: usize, index: usize) ?types.Diff {
    if (tool >= s.tools.items.len) return null;
    const t = &s.tools.items[tool];
    if (index >= t.content.len) return null;
    return switch (t.content[index]) {
        .diff => |d| d,
        else => null,
    };
}

/// The first option of `kinds` that the request offers.
pub fn firstOf(options: []const types.PermissionOption, kinds: []const types.PermissionKind) ?types.PermissionOption {
    for (kinds) |k| for (options) |o| if (o.kind == k) return o;
    return null;
}

test {
    _ = @import("_test/rows.zig");
}
