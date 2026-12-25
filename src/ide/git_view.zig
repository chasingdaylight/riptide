//! The Git view (#342): the project's branch, its upstream and how far
//! ahead and behind, and the changed files by group (conflicted, staged,
//! changed, untracked), each with its kind of change, as `git status`
//! gives them (`git_status.zig`); a click on a file, or Return on the
//! selected one, opens its diff (`git_diff_view.zig`). Rows as the
//! Problems view's. It changes the repository too (#384;
//! `git_commands.zig`): buttons on each file and group stage, unstage and
//! discard, a row of buttons commits, switches and deletes branches,
//! fetches, pushes, pulls and stashes, a merge, a rebase, a cherry-pick or a
//! revert under way is said and can be gone on with or aborted, and line edits hold the commit's message and a new
//! branch's name.

const std = @import("std");
const git_commands = @import("git_commands.zig");
const git_diffs = @import("git_diffs.zig");
const git_status = @import("git_status.zig");
const project_mod = @import("../project/__root__.zig");
const git_rows = @import("git_rows.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const status = project_mod.git.status;
const Context = ui.panels.View.Context;
const Spec = ui.commands.Spec;

pub const name = "git";

pub const specs = [_]Spec{
    .{ .name = "refresh_git", .display_name = "Refresh Git Status", .description = "Reads the project's git status again, for the Git view.", .search_tags = "git,status,refresh,changes" },
};

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
    /// The file of the row the cursor is on, at the last build.
    selected: ?usize = null,
    /// The field being edited, one at a time
    edit_buf: [512]u8 = undefined,
    edit: ui.widgets.Edit = .{ .buffer = &.{} },
    /// The command of the field last pressed, which has the focus of the two.
    field: []const u8 = "",
    /// Whether a field was edited at the last build: Return is then its own.
    editing: bool = false,
    message_buf: [512]u8 = undefined,
    message_len: usize = 0,
    branch_buf: [128]u8 = undefined,
    branch_len: usize = 0,
    /// The commits and branches seen made, so that their fields empty.
    messages_done: u64 = 0,
    branches_made: u64 = 0,
};

/// A row: the branch's, the buttons', the message's, the new branch's, a
/// group's heading, or a file's.
const Row = union(enum) {
    branch,
    buttons,
    message,
    new_branch,
    group: status.Group,
    file: usize,
};

/// The rows before the first group.
const head_rows = 4;

/// What the Git tab `tab` holds for its commands, or the first Git tab's.
pub fn selection(fr: *Frame, tab: u64) git_commands.Selection {
    const st = stateOf(fr, tab) orelse return .{};
    return .{ .file = st.selected, .message = st.message_buf[0..st.message_len], .branch = st.branch_buf[0..st.branch_len] };
}

fn stateOf(fr: *Frame, tab: u64) ?*TabState {
    if (fr.tree.tabFromId(tab)) |t| if (std.mem.eql(u8, t.view, name)) return fr.panel_frame.states.find(TabState, tab);
    var it: ?*ui.panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, name)) return fr.panel_frame.states.find(TabState, t.id);
    };
    return null;
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    if (fr.projects.current == null) return text_view.message(ctx, "No project is open.");
    const g = &fr.git;
    g.wanted = true;
    switch (g.state) {
        .unknown, .reading => return text_view.message(ctx, "Reading git's status"),
        .no_git => return text_view.message(ctx, "The Git view needs the git program, and none was found on PATH."),
        .no_repository => return text_view.message(ctx, "The project's folder is not in a git repository."),
        .failed => return text_view.message(ctx, try s.buildArena().print("git failed: {s}", .{g.message})),
        .read => {},
    }
    const arena = s.buildArena();
    var rows: std.ArrayList(Row) = .empty;
    try rows.appendSlice(arena, &.{ .branch, .buttons, .message, .new_branch });
    for (std.enums.values(status.Group)) |grp| {
        if (g.status.count(grp) == 0) continue;
        try rows.append(arena, .{ .group = grp });
        for (g.status.files, 0..) |f, i| if (f.group == grp) try rows.append(arena, .{ .file = i });
    }
    const st = try ctx.state(TabState);
    st.edit.buffer = &st.edit_buf;
    if (st.messages_done != fr.git_writes.messages_done) {
        st.messages_done = fr.git_writes.messages_done;
        st.message_len = 0;
    }
    if (st.branches_made != fr.git_writes.branches_made) {
        st.branches_made = fr.git_writes.branches_made;
        st.branch_len = 0;
    }
    const row_h = @floor(s.top(.font_size) * 2.2);
    const n: i64 = @intCast(rows.items.len);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = head_rows + 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    st.selected = if (st.cursor[1] >= 1 and st.cursor[1] <= n) switch (rows.items[@intCast(st.cursor[1] - 1)]) {
        .file => |x| x,
        else => null,
    } else null;
    _ = try s.push(.focus_active, if (st.editing) .off else .on);
    st.editing = false;
    const focused = s.isFocusActive();
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const r = rows.items[index];
        switch (r) {
            .buttons, .message, .new_branch => {
                const out = try git_rows.build(fr, s, st, r, ctx.tab.id);
                if (out.editing) {
                    fr.text_edit_mode = true;
                    st.editing = true;
                }
                pressed = pressed or out.pressed;
                continue;
            },
            else => {},
        }
        const sig = try row(fr, s, g, r, i + 1 == st.cursor[1], ctx.tab.id, i);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const c = chosen orelse return;
    const fi = switch (rows.items[c]) {
        .file => |x| x,
        else => return,
    };
    try git_diffs.open(fr, arena, g.status.files[fi]);
}

/// The words of the branch's row.
fn branchLine(arena: std.mem.Allocator, st: status.Status) std.mem.Allocator.Error![]const u8 {
    const head = if (st.branch.len != 0)
        try arena.print("On {s}", .{st.branch})
    else
        try arena.print("Detached at {s}", .{st.commit[0..@min(st.commit.len, 10)]});
    const first = if (st.commit.len == 0) ", no commits yet" else "";
    if (st.upstream.len == 0) return arena.print("{s}{s}", .{ head, first });
    const ab = if (!st.upstream_exists)
        "not on the remote"
    else if (st.ahead == 0 and st.behind == 0)
        "up to date"
    else
        try arena.print("{d} ahead, {d} behind", .{ st.ahead, st.behind });
    return arena.print("{s}{s}, tracking {s}: {s}", .{ head, first, st.upstream, ab });
}

/// The words for what is under way: a rebase's branch, as the head is
/// detached meanwhile, and how far it is.
fn underWayLine(arena: std.mem.Allocator, u: project_mod.git.UnderWay) std.mem.Allocator.Error![]const u8 {
    return switch (u.kind) {
        .merge => "merging",
        .cherry_pick => "cherry-picking",
        .revert => "reverting",
        .rebase => {
            const what = if (u.branch.len != 0) try arena.print("rebasing {s}", .{u.branch}) else "rebasing";
            if (u.step == 0 or u.steps == 0) return what;
            return arena.print("{s}, commit {d} of {d}", .{ what, u.step, u.steps });
        },
    };
}

fn row(fr: *Frame, s: *core.State, g: *const git_status.Git, r: Row, selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
    const fs = s.top(.font_size);
    const arena = s.buildArena();
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const clickable = if (r == .file) flag.clickable | flag.draw_hot_effects else 0;
    const box = try s.buildBoxFromPrint(clickable | background, "##git_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.push(.text_padding, fs * 0.5);
    defer _ = s.pop(.text_padding);
    _ = try s.push(.pref_width, .textDim(1, 1));
    defer _ = s.pop(.pref_width);
    switch (r) {
        .branch => {
            _ = try ui.widgets.label(s, try branchLine(arena, g.status));
            if (g.under_way) |u| {
                _ = try s.setNextTag("neutral");
                _ = try ui.widgets.label(s, try underWayLine(arena, u));
            }
            if (g.status.files.len == 0) {
                _ = try s.setNextTag("weak");
                _ = try ui.widgets.label(s, "nothing changed");
            }
            if (g.under_way) |u| try git_rows.underWayButtons(fr, s, u.kind, tab_id);
        },
        .buttons, .message, .new_branch => {},
        .group => |grp| {
            _ = try s.setNextTag("weak");
            const title = switch (grp) {
                .conflicted => "Conflicted",
                .staged => "Staged",
                .changed => "Changed",
                .untracked => "Untracked",
            };
            _ = try ui.widgets.label(s, try arena.print("{s} ({d})", .{ title, g.status.count(grp) }));
            try git_rows.groupButtons(fr, s, grp, tab_id);
        },
        .file => |fi| {
            const f = g.status.files[fi];
            _ = try s.spacer(.px(fs, 1));
            _ = try s.setNextTag(switch (f.change) {
                .unmerged, .deleted => "bad",
                .added, .untracked => "good",
                .modified, .type_changed, .renamed, .copied => "neutral",
            });
            _ = try ui.widgets.label(s, f.change.word());
            _ = try ui.widgets.label(s, f.path);
            if (f.from.len != 0) {
                _ = try s.setNextTag("weak");
                _ = try ui.widgets.label(s, try arena.print("from {s}", .{f.from}));
            }
            try git_rows.fileButtons(fr, s, f, tab_id);
        },
    }
    return s.signalFromBox(box);
}
