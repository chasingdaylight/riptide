//! The tab of a proposed edit (#465): the file's text against the text
//! Claude Code proposes, in the Git Diff tab's rows, with Accept and
//! Reject for the whole edit on its first row and for each hunk on the
//! hunk's heading (emanspeaks, 2026-12-23; #456). The edit ends once each
//! hunk is accepted or rejected, or by Accept (the hunks not rejected) or
//! Reject (all) of the whole; then the file is written with the hunks
//! accepted and saved (`ide_diffs.zig`). A click on a line, or Return on
//! the selected one, opens the file at it.

const std = @import("std");
const git_diff_view = @import("../git_diff_view.zig");
const text_view = @import("../text_view.zig");
const ui = @import("../../ui/__root__.zig");
const ide_diffs = @import("ide_diffs.zig");
const Proposals = @import("Proposals.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;
const Proposal = Proposals.Proposal;

pub const name = "proposed_edit";

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
};

/// `Proposed NAME`, the file's name.
pub fn title(arena: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8 {
    const p = user orelse return "Proposed Edit";
    const fr: *Frame = @ptrCast(@alignCast(p));
    const pr = fr.claude_ide.proposals.byTab(tab.id) orelse return "Proposed Edit";
    return arena.print("Proposed {s}", .{std.Io.Dir.path.basename(pr.path)});
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const pr = fr.claude_ide.proposals.byTab(ctx.tab.id) orelse return text_view.message(ctx, "The agent no longer waits for this edit.");

    // a row for the whole, then the diff's lines
    const n: i64 = @intCast(pr.lines.len + 1);
    const st = try ctx.state(TabState);
    const params: widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = @floor(s.top(.font_size) * 1.8),
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var choice: ?Choice = null;
    var hunk: usize = 0;
    // the hunk of the first visible line
    for (pr.lines[0..@min(pr.lines.len, @as(usize, @intCast(@max(sl.visible_row_range.min - 1, 0))))]) |l| hunk += @intFromBool(l.kind == .hunk);
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const selected = i + 1 == st.cursor[1];
        if (index == 0) {
            const o = try top(s, pr, ctx.tab.id);
            pressed = pressed or o.pressed;
            choice = choice orelse o.choice;
            continue;
        }
        const l = pr.lines[index - 1];
        const box = try git_diff_view.beginLine(s, fr, l, ctx.tab.id, index, selected);
        if (l.kind == .hunk) {
            _ = try s.spacer(.pct(1, 0));
            const o = try hunkButtons(s, pr, hunk, ctx.tab.id);
            pressed = pressed or o.pressed;
            choice = choice orelse o.choice;
            hunk += 1;
        }
        const sig = git_diff_view.endLine(s, box);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    if (choice) |c| try ide_diffs.choose(fr, pr, c.hunk, c.what);
    const c = chosen orelse return;
    if (c == 0) return;
    const l = pr.lines[c - 1];
    if (l.at == 0) return;
    try fr.queue.push("find_code_location", .{ .string = try s.buildArena().print("{s}:{d}", .{ pr.path, l.at }) });
}

/// A button's choice: a hunk's, or the whole edit's (`hunk` null).
const Choice = struct { hunk: ?usize, what: Proposals.Choice };

const Outcome = struct { pressed: bool = false, choice: ?Choice = null };

fn top(s: *core.State, pr: *const Proposal, tab: u64) core.Error!Outcome {
    _ = try s.setNext(.child_layout_axis, .x);
    const box = try s.buildBoxFromPrint(0, "##proposal_top_{d}", .{tab});
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    const arena = s.buildArena();
    const what = if (pr.hunks.len == 0)
        try arena.print("The agent proposes no change to {s}.", .{std.Io.Dir.path.basename(pr.path)})
    else
        try arena.print("The agent proposes {d} change{s} to {s}.", .{ pr.hunks.len, if (pr.hunks.len == 1) "" else "s", std.Io.Dir.path.basename(pr.path) });
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, what);
    return buttons(s, null, try arena.print("{d}", .{tab}));
}

fn hunkButtons(s: *core.State, pr: *const Proposal, hunk: usize, tab: u64) core.Error!Outcome {
    const arena = s.buildArena();
    const c = if (hunk < pr.hunks.len) pr.hunks[hunk] else return .{};
    if (c != .open) {
        _ = try s.setNext(.pref_width, .textDim(1, 1));
        _ = try s.setNextTag(if (c == .accepted) "good" else "bad");
        _ = try widgets.label(s, if (c == .accepted) "Accepted" else "Rejected");
        return .{};
    }
    return buttons(s, hunk, try arena.print("{d}_{d}", .{ tab, hunk }));
}

/// Accept and Reject, of the hunk `hunk` or of the whole.
fn buttons(s: *core.State, hunk: ?usize, key: []const u8) core.Error!Outcome {
    const arena = s.buildArena();
    var out: Outcome = .{};
    for ([_]Proposals.Choice{ .accepted, .rejected }) |what| {
        _ = try s.setNext(.pref_width, .textDim(1, 1));
        const label = if (hunk == null) (if (what == .accepted) "Accept" else "Reject") else if (what == .accepted) "Accept Hunk" else "Reject Hunk";
        const sig = try widgets.button(s, try arena.print("{s}###proposal_{t}_{s}", .{ label, what, key }));
        out.pressed = out.pressed or sig.pressed();
        if (sig.clicked()) out.choice = .{ .hunk = hunk, .what = what };
    }
    return out;
}
