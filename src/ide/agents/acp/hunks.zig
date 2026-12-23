//! The hunks of an ACP agent's edit accepted and rejected one by one (#525,
//! option 3: emanspeaks, 2026-12-24). A permission request is answered for
//! the whole tool call, and the answer carries no text ("Requesting
//! Permission" of the Agent Client Protocol, schema 1.39.1), so once each
//! hunk is decided the call is allowed only where all are accepted; else it
//! is rejected, and the hunks kept are given to the agent as the first text
//! of the next prompt, for it to make the smaller edit again, which is
//! asked about again.

const std = @import("std");
const rstd = @import("rstd");
const Agents = @import("Agents.zig");
const Connection = @import("Connection.zig");
const Diffs = @import("Diffs.zig");
const Proposals = @import("../Proposals.zig");
const rows = @import("rows.zig");

const Allocator = std.mem.Allocator;
const Session = rstd.acp.Session;
const types = rstd.acp.types;
const Choice = Proposals.Choice;
const diff = rstd.text.diff;

/// A hunk of a tool call's diff: the content it is in, and which it is.
pub const Hunk = struct { content: usize, index: usize };

/// Whether the hunks of the call asked about can be decided one by one:
/// only where it can be both allowed and, this once, rejected.
pub fn offered(asked: *const Session.Asked) bool {
    return allows(asked) != null and rows.firstOf(asked.options, &.{.reject_once}) != null;
}

fn allows(asked: *const Session.Asked) ?types.PermissionOption {
    return rows.firstOf(asked.options, &.{ .allow_once, .allow_always });
}

/// Decides `hunk` of the tool call `tool`, or without one the whole call:
/// its hunks not decided yet accepted, or all of them rejected. Answers the
/// agent once none is left; whether it is to be told of hunks kept.
pub fn decide(t: *Agents.Tab, c: *Connection, tool: []const u8, hunk: ?Hunk, what: Choice, arena: Allocator) Allocator.Error!bool {
    const asked = c.session.askedAbout(tool) orelse return false;
    const call = c.session.tool(tool) orelse return false;
    const yes = allows(asked);
    const no = rows.firstOf(asked.options, &.{ .reject_once, .reject_always });
    var open = false;
    var rejected = false;
    var kept = false;
    for (call.content, 0..) |x, i| {
        if (x != .diff) continue;
        const list = try t.diffs.choices(tool, i, x.diff, asked.id);
        for (list, 0..) |*h, k| {
            if (hunk) |one| {
                if (one.content == i and one.index == k) h.* = what;
            } else if (what == .rejected or h.* == .open) h.* = what;
            open = open or h.* == .open;
            rejected = rejected or h.* == .rejected;
            kept = kept or h.* == .accepted;
        }
    }
    // an edit without a hunk has only its whole
    if (hunk == null and what == .rejected) rejected = true;
    if (open) return false;
    if (!rejected) {
        if (yes) |o| try c.choose(tool, o.id);
        return false;
    }
    if (kept) if (try note(arena, t, call, asked.id)) |n| try t.attachments.addNote(n.path, n.text);
    if (no) |o| try c.choose(tool, o.id);
    return kept;
}

const Note = struct { path: []const u8, text: []const u8 };

/// What the agent is told of the hunks kept, and the first file of theirs.
fn note(arena: Allocator, t: *Agents.Tab, call: *const Session.Tool, ask: rstd.lsp.jsonrpc.Id) Allocator.Error!?Note {
    var first: ?[]const u8 = null;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, "I accepted only part of an edit you asked to make, so it was rejected as a whole and nothing of it was written. Make the edit again with these changes only, leaving out the rest of it:\n");
    for (call.content, 0..) |x, i| {
        if (x != .diff) continue;
        const list = try t.diffs.choices(call.id, i, x.diff, ask);
        const take = try arena.alloc(bool, list.len);
        for (take, list) |*y, h| y.* = h == .accepted;
        const before = x.diff.old_text orelse "";
        const after = try diff.apply(arena, before, x.diff.new_text, Proposals.context, take);
        const text = try diff.unified(arena, before, after, Proposals.context);
        if (text.len == 0) continue;
        first = first orelse x.diff.path;
        const fence = try fenceFor(arena, text);
        try out.print(arena, "\n{s}\n{s}diff\n{s}{s}\n", .{ x.diff.path, fence, text, fence });
    }
    return .{ .path = first orelse return null, .text = out.items };
}

/// A Markdown fence longer than any run of backticks in `text`.
fn fenceFor(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var longest: usize = 2;
    var run: usize = 0;
    for (text) |ch| {
        run = if (ch == '`') run + 1 else 0;
        longest = @max(longest, run);
    }
    const out = try arena.alloc(u8, longest + 1);
    @memset(out, '`');
    return out;
}

test {
    _ = @import("_test/hunks.zig");
}
