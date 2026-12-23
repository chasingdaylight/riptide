//! The diff tools of Claude Code's `ide` server (#465): `openDiff` shows
//! a proposed edit in a tab of its own (`proposal_view.zig`) and waits;
//! once it is accepted, the file is written with the hunks accepted and
//! saved, and the call answered `FILE_SAVED` with that text, as the
//! third-party editors answer; rejected, `DIFF_REJECTED` with the tab's
//! name. A call with the name of an open diff replaces it, the call before
//! answered as rejected; `close_tab` and `closeAllDiffTabs` close them,
//! and a diff whose call is gone (its connection closed) closes too.

const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");
const file_edits = @import("../file_edits.zig");
const file_tabs = @import("../file_tabs.zig");
const ide_files = @import("ide_files.zig");
const proposal_view = @import("proposal_view.zig");
const tools = @import("tools.zig");
const Proposals = @import("Proposals.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Reply = tools.Reply;
const diff = rstd.text.diff;
const Proposal = Proposals.Proposal;

/// The answer of the tool `req` names, if it is one of these.
pub fn answer(fr: *Frame, arena: Allocator, req: tools.Request) Allocator.Error!?Reply {
    const which = std.meta.stringToEnum(enum { openDiff, close_tab, closeAllDiffTabs }, req.call.name) orelse return null;
    return switch (which) {
        .openDiff => try open(fr, arena, req),
        .close_tab => {
            var args: tools.Args = .{ .v = req.call.arguments };
            const name = args.string("tab_name");
            if (try args.failure(arena)) |f| return f;
            if (fr.claude_ide.proposals.byName(name orelse "")) |p| end(fr, p, .rejected);
            return .{ .answer = .{ .text = "TAB_CLOSED" } };
        },
        .closeAllDiffTabs => {
            var n: usize = 0;
            for (fr.claude_ide.proposals.list.items) |p| if (p.outcome == null) {
                end(fr, p, .rejected);
                n += 1;
            };
            return .{ .answer = .{ .text = try arena.print("CLOSED_{d}_DIFF_TABS", .{n}) } };
        },
    };
}

fn open(fr: *Frame, arena: Allocator, req: tools.Request) Allocator.Error!Reply {
    const props = &fr.claude_ide.proposals;
    // asked again each frame until the user decides
    if (props.bySerial(req.serial)) |p| return outcomeOf(fr, arena, p);
    var args: tools.Args = .{ .v = req.call.arguments };
    const old_path = args.string("old_file_path");
    const new_path = args.string("new_file_path");
    const contents = args.string("new_file_contents");
    const name = args.string("tab_name");
    if (try args.failure(arena)) |f| return f;
    const io = fr.io orelse return tools.fail("RIPTIDE cannot read files here");
    const old = absolute(fr, arena, old_path orelse return tools.fail("old_file_path is a string")) catch return error.OutOfMemory;
    const new = absolute(fr, arena, new_path orelse return tools.fail("new_file_path is a string")) catch return error.OutOfMemory;
    const after = contents orelse return tools.fail("new_file_contents is a string");
    const tab_name = name orelse return tools.fail("tab_name is a string");
    // the file as it is: its buffer where it is open, else on disk, else none
    const before = if (ide_files.find(fr, old)) |d|
        try d.buf.slice(arena, .{ .min = 0, .max = d.buf.len() })
    else
        Io.Dir.cwd().readFileAlloc(io, old, arena, .limited(64 << 20)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.FileNotFound => "",
            else => return tools.fail(try arena.print("The file could not be read: {s}", .{old})),
        };
    // one of the same name is replaced, its tab kept
    var tab: u64 = 0;
    if (props.byName(tab_name)) |prev| {
        tab = prev.tab;
        prev.tab = 0;
        prev.outcome = .rejected;
    }
    const p = try props.add(tab_name, req.serial, new, before, after);
    p.tab = tab;
    if (fr.tree.tabFromId(tab) == null) {
        const panel = file_tabs.textPanel(fr);
        const t = try fr.tree.openTab(panel, proposal_view.name);
        try fr.tree.setTabExpr(t, tab_name);
        p.tab = t.id;
        fr.tree.focusPanel(panel);
    }
    fr.redrawIn(0);
    return .asking;
}

fn absolute(fr: *Frame, arena: Allocator, p: []const u8) Allocator.Error![]const u8 {
    if (Io.Dir.path.isAbsolute(p)) return p;
    const root = if (fr.projects.current) |*pr| pr.root else return p;
    return Io.Dir.path.join(arena, &.{ root, p });
}

/// The answer once the user decided; the proposal let go then.
fn outcomeOf(fr: *Frame, arena: Allocator, p: *Proposal) Allocator.Error!Reply {
    const o = p.outcome orelse return .asking;
    const reply: Reply = switch (o) {
        .saved => |text| .{ .answer = .{ .text = "FILE_SAVED", .more = try arena.dupe([]const u8, &.{try arena.dupe(u8, text)}) } },
        .rejected => .{ .answer = .{ .text = "DIFF_REJECTED", .more = try arena.dupe([]const u8, &.{try arena.dupe(u8, p.name)}) } },
        .failed => |why| tools.fail(try arena.dupe(u8, why)),
    };
    closeTab(fr, p);
    fr.claude_ide.proposals.remove(p);
    return reply;
}

/// Ends `p` as `o`, its tab closed.
fn end(fr: *Frame, p: *Proposal, o: Proposals.Outcome) void {
    p.outcome = o;
    closeTab(fr, p);
    fr.redrawIn(0);
}

fn closeTab(fr: *Frame, p: *Proposal) void {
    if (fr.tree.tabFromId(p.tab)) |t| fr.tree.closeTab(t);
    p.tab = 0;
}

/// The user's Accept or Reject of hunk `hunk`, or of the whole (null):
/// the whole's Accept takes the hunks not rejected, its Reject all of
/// them; once each hunk is decided the file is written and saved.
pub fn choose(fr: *Frame, p: *Proposal, hunk: ?usize, what: Proposals.Choice) Allocator.Error!void {
    if (p.outcome != null) return;
    if (hunk) |h| {
        if (h < p.hunks.len) p.hunks[h] = what;
    } else for (p.hunks) |*h| {
        if (what == .rejected or h.* == .open) h.* = what;
    }
    // an edit of no change is accepted as it is
    if (p.hunks.len != 0 and !p.decided()) return;
    if (hunk == null and what == .rejected or p.hunks.len != 0 and !p.anyAccepted()) return end(fr, p, .rejected);
    const text = try p.accepted(p.arena.allocator());
    end(fr, p, try write(fr, p, text));
}

/// Writes `text` to `p`'s file and saves it: through its buffer, its lines
/// that differ replaced as one step of its history, where it is open.
fn write(fr: *Frame, p: *Proposal, text: []const u8) Allocator.Error!Proposals.Outcome {
    const io = fr.io orelse return .{ .failed = "RIPTIDE cannot write files here" };
    const base = Io.Dir.path.basename(p.path);
    if (ide_files.find(fr, p.path)) |d| {
        const a = p.arena.allocator();
        const reps = try replacements(a, try d.buf.slice(a, .{ .min = 0, .max = d.buf.len() }), text);
        if (reps.len != 0 and !try file_edits.apply(d, reps)) return .{ .failed = "The file's text could not be replaced" };
        fr.documents.save(io, d) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidUtf8 => return .{ .failed = "The text is not valid UTF-8 for a UTF-16 file" },
            error.CannotWrite => return .{ .failed = "The file could not be written" },
        };
    } else {
        Io.Dir.cwd().writeFile(io, .{ .sub_path = p.path, .data = text }) catch return .{ .failed = "The file could not be written" };
        fr.documents.stale = true;
    }
    fr.projects.markStale();
    var buf: [256]u8 = undefined;
    fr.setStatus(std.fmt.bufPrint(&buf, "Saved {s} as accepted", .{base}) catch "Saved the accepted edit");
    return .{ .saved = text };
}

/// The replacements that make `old` into `new`, a run of lines each.
fn replacements(arena: Allocator, old: []const u8, new: []const u8) Allocator.Error![]rstd.text.Replacement {
    const ol = try diff.split(arena, old);
    const nl = try diff.split(arena, new);
    const rs = try diff.regions(arena, ol, nl);
    const starts = try arena.alloc(u64, ol.len + 1);
    starts[0] = 0;
    for (ol, 0..) |l, i| starts[i + 1] = starts[i] + l.len;
    const out = try arena.alloc(rstd.text.Replacement, rs.len);
    for (rs, out) |r, *o| o.* = .{
        .range = .{ .min = starts[r.old], .max = starts[r.old + r.old_len] },
        .text = try std.mem.concat(arena, u8, nl[r.new..][0..r.new_len]),
    };
    return out;
}

/// Closes the diffs whose call is gone (its connection closed, or the
/// call canceled), and rejects those whose tab the user closed.
pub fn endFrame(fr: *Frame) void {
    const props = &fr.claude_ide.proposals;
    var i: usize = 0;
    while (i < props.list.items.len) {
        const p = props.list.items[i];
        if (!fr.claude_ide.core.isWaiting(p.serial)) {
            closeTab(fr, p);
            props.remove(p);
            continue;
        }
        if (p.outcome == null and fr.tree.tabFromId(p.tab) == null) p.outcome = .rejected;
        i += 1;
    }
}

test {
    _ = @import("_test/ide_diffs.zig");
}
