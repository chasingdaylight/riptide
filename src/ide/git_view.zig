//! The Git view (#342): the project's branch, its upstream and how far
//! ahead and behind, and the changed files by group (conflicted, staged,
//! changed, untracked), each with its kind of change, as `git status`
//! gives them (`git_status.zig`); a click on a file, or Return on the
//! selected one, opens it. Rows as the Problems view's.

const std = @import("std");
const git_status = @import("git_status.zig");
const project_mod = @import("../project/__root__.zig");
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
};

/// A row: the branch's, a group's heading, or a file's.
const Row = union(enum) {
    branch,
    group: status.Group,
    file: usize,
};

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
    try rows.append(arena, .branch);
    for (std.enums.values(status.Group)) |grp| {
        if (g.status.count(grp) == 0) continue;
        try rows.append(arena, .{ .group = grp });
        for (g.status.files, 0..) |f, i| if (f.group == grp) try rows.append(arena, .{ .file = i });
    }
    const st = try ctx.state(TabState);
    const row_h = @floor(s.top(.font_size) * 2.2);
    const n: i64 = @intCast(rows.items.len);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const sig = try row(s, g, rows.items[index], i + 1 == st.cursor[1], ctx.tab.id, i);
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
    const f = g.status.files[fi];
    // a deleted file has nothing to open
    if (f.change == .deleted) return;
    try fr.queue.push("open", .{ .string = try git_status.pathOf(fr, arena, f) });
}

/// The words of the branch's row.
fn branchLine(arena: std.mem.Allocator, st: status.Status) std.mem.Allocator.Error![]const u8 {
    const head = if (st.branch.len != 0)
        try arena.print("On {s}", .{st.branch})
    else
        try arena.print("Detached at {s}", .{st.commit[0..@min(st.commit.len, 10)]});
    const first = if (st.commit.len == 0) ", no commits yet" else "";
    if (st.upstream.len == 0) return arena.print("{s}{s}", .{ head, first });
    const ab = if (st.ahead == 0 and st.behind == 0)
        "up to date"
    else
        try arena.print("{d} ahead, {d} behind", .{ st.ahead, st.behind });
    return arena.print("{s}{s}, tracking {s}: {s}", .{ head, first, st.upstream, ab });
}

fn row(s: *core.State, g: *const git_status.Git, r: Row, selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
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
            if (g.status.files.len == 0) {
                _ = try s.setNextTag("weak");
                _ = try ui.widgets.label(s, "nothing changed");
            }
        },
        .group => |grp| {
            _ = try s.setNextTag("weak");
            const title = switch (grp) {
                .conflicted => "Conflicted",
                .staged => "Staged",
                .changed => "Changed",
                .untracked => "Untracked",
            };
            _ = try ui.widgets.label(s, try arena.print("{s} ({d})", .{ title, g.status.count(grp) }));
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
        },
    }
    return s.signalFromBox(box);
}
