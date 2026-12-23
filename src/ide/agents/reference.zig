//! Send Reference to Agent (#459; the Code menu and the palette): the
//! focused text tab's file and selected lines go to the agent tab last
//! focused, typed into its terminal as a paste would be (bracketed where
//! the program asked for it), then that tab is focused. The reference is
//! opencode's VS Code extension's, `@PATH#START-END`, and for Claude Code
//! the form its JetBrains documentation shows, `@PATH#LSTART-END`; one
//! line is `#N` (`#LN`), no selection names the file alone. The path is
//! from the project's folder, with forward slashes; 1-based lines, a
//! selection ending at a line's start not counting that line. A Claude
//! Code connected to its `ide` server is sent `at_mentioned` instead (#464).

const std = @import("std");
const rstd = @import("rstd");
const input = @import("../terminal/input.zig");
const ui = @import("../../ui/__root__.zig");
const Frame = @import("../Frame.zig");
const Profiles = @import("../terminal/Profiles.zig");

const Allocator = std.mem.Allocator;
const Buffer = rstd.text.Buffer;
const Selection = rstd.text.Selection;
const Status = ui.commands.Availability.Status;
const path = std.Io.Dir.path;

pub const spec: ui.commands.Spec = .{
    .name = "send_reference_to_agent",
    .display_name = "Send Reference to Agent",
    .description = "Types the file and the selected lines into the agent's terminal last focused, as @PATH#START-END.",
    .search_tags = "agent,claude,opencode,mention,reference,context",
};

/// The first and last lines of `sel`, 1-based; null for an empty one.
pub fn linesOf(buf: *const Buffer, sel: Selection) ?[2]u64 {
    if (sel.isEmpty()) return null;
    const r = sel.range();
    const first = buf.lineOf(r.min);
    var last = buf.lineOf(r.max);
    // a selection ending at a line's start does not take that line
    if (last > first and buf.lineStart(last) == r.max) last -= 1;
    return .{ first + 1, last + 1 };
}

/// The reference to `rel` and `lines` as `agent` reads it, in `arena`.
pub fn text(arena: Allocator, agent: Profiles.Agent, rel: []const u8, lines: ?[2]u64) Allocator.Error![]const u8 {
    const l = lines orelse return std.mem.concat(arena, u8, &.{ "@", rel });
    const mark = switch (agent) {
        .claude => "#L",
        .opencode => "#",
    };
    if (l[0] == l[1]) return arena.print("@{s}{s}{d}", .{ rel, mark, l[0] });
    return arena.print("@{s}{s}{d}-{d}", .{ rel, mark, l[0], l[1] });
}

/// `file` from the folder `root`, with forward slashes; the whole path
/// outside it.
pub fn relative(arena: Allocator, root: []const u8, file: []const u8) Allocator.Error![]const u8 {
    var rel = file;
    if (root.len != 0 and file.len > root.len and std.ascii.eqlIgnoreCase(file[0..root.len], root)) {
        const rest = file[root.len..];
        if (rest[0] == '\\' or rest[0] == '/') rel = rest[1..] else if (path.isSep(root[root.len - 1])) rel = rest;
    }
    const out = try arena.dupe(u8, rel);
    std.mem.replaceScalar(u8, out, '\\', '/');
    return out;
}

/// Whether it can run: an agent tab is open and a text tab of a file is
/// `tab`.
pub fn status(fr: *Frame, tab: ui.panels.Panel.Id) Status {
    if (fr.terminals.lastAgent() == null) return .{ .enabled = false };
    const t = fr.textTab(tab) orelse return .{ .enabled = false };
    return .{ .enabled = fr.documents.find(t.expr) != null };
}

/// Sends the reference of the text tab `tab` to the agent tab last focused.
pub fn send(fr: *Frame, tab: ui.panels.Panel.Id, arena: Allocator) Allocator.Error!void {
    const session = fr.terminals.lastAgent() orelse return fr.setStatus("No agent's terminal is open");
    const agent = session.agent orelse return;
    const t = fr.textTab(tab) orelse return fr.setStatus("Send Reference to Agent needs a file's tab");
    const doc = fr.documents.find(t.expr) orelse return;
    const root = if (fr.projects.current) |*p| p.root else "";
    const lines = linesOf(&doc.buf, doc.buf.primarySelection());
    const ref = try text(arena, agent, try relative(arena, root, t.expr), lines);
    // a Claude Code connected to its server takes it as an at-mention (#464)
    const mentioned = agent == .claude and try fr.claude_ide.mention(arena, t.expr, lines);
    if (!mentioned) {
        var bytes: std.ArrayList(u8) = .empty;
        try input.paste(arena, try std.mem.concat(arena, u8, &.{ ref, " " }), session.screen.modes, &bytes);
        try session.send(bytes.items);
    }
    if (fr.tree.tabFromId(session.tab)) |at| {
        fr.tree.focusTab(at.panel, at);
        fr.tree.focusPanel(at.panel);
    }
    fr.setStatus(try arena.print("Sent {s} to the agent", .{ref}));
}

test {
    _ = @import("_test/reference.zig");
}
