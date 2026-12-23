//! The Git Diff view (#343): a file's diff as git gives it
//! (`git_diffs.zig`), a row per line with its numbers on the old and the
//! new side, added lines in the theme's `good` color and removed ones in
//! `bad`; a click on a line, or Return on the selected one, opens the file
//! at it. Rows as the Find Results view's. A hunk's heading has buttons that
//! stage, unstage or discard it (`git_hunks.zig`; #384).

const std = @import("std");
const rstd = @import("rstd");
const git_diffs = @import("git_diffs.zig");
const git_rows = @import("git_rows.zig");
const git_status = @import("git_status.zig");
const project_mod = @import("../project/__root__.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const diff = project_mod.git.diff;
const draw = rstd.rgl.drawlist;
const flag = core.box_flag;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;

pub const name = git_diffs.view_name;

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
};

/// The diff of the Git Diff tab `tab`, or of the first one shown, and the line
/// its cursor is on, from 0.
pub const At = struct { entry: *git_diffs.Entry, line: ?usize };

pub fn at(fr: *Frame, tab: u64) Allocator.Error!?At {
    const t = tabOf(fr, tab) orelse return null;
    const e = (try fr.git_diffs.get(t.expr)) orelse return null;
    const st = fr.panel_frame.states.find(TabState, t.id);
    const line: ?usize = if (st) |x| (if (x.cursor[1] >= 1) @intCast(x.cursor[1] - 1) else null) else null;
    return .{ .entry = e, .line = line };
}

fn tabOf(fr: *Frame, tab: u64) ?*Tab {
    if (fr.tree.tabFromId(tab)) |t| if (std.mem.eql(u8, t.view, name)) return t;
    // one shown in its panel
    var it: ?*ui.panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) if (p.selected_tab) |t| {
        if (std.mem.eql(u8, t.view, name)) return t;
    };
    return null;
}

/// `Diff NAME`, and where it is staged, `(staged)` after it.
pub fn title(arena: Allocator, tab: *const Tab, _: ?*anyopaque) Allocator.Error![]const u8 {
    const f = git_diffs.fileOf(tab.expr) orelse return "Git Diff";
    const base = std.Io.Dir.path.basenamePosix(f.path);
    return if (f.group == .staged) arena.print("Diff {s} (staged)", .{base}) else arena.print("Diff {s}", .{base});
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    if (fr.projects.current == null) return text_view.message(ctx, "No project is open.");
    // the repository's top folder comes with the status
    fr.git.wanted = true;
    if (fr.git.state == .no_git) return text_view.message(ctx, "The Git view needs the git program, and none was found on PATH.");
    if (fr.git.state == .no_repository) return text_view.message(ctx, "The project's folder is not in a git repository.");
    const e = (try fr.git_diffs.get(ctx.tab.expr)) orelse return text_view.message(ctx, "This tab names no file's diff.");
    switch (e.state) {
        .reading => return text_view.message(ctx, "Reading the diff"),
        .no_git => return text_view.message(ctx, "The Git view needs the git program, and none was found on PATH."),
        .failed => return text_view.message(ctx, try s.buildArena().print("git failed: {s}", .{e.message})),
        .read => {},
    }
    if (e.lines.len == 0) return text_view.message(ctx, "No changes.");
    const st = try ctx.state(TabState);
    const row_h = @floor(s.top(.font_size) * 1.8);
    const n: i64 = @intCast(e.lines.len);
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
        const sig = try row(s, fr, e, index, i + 1 == st.cursor[1], ctx.tab.id);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const c = chosen orelse return;
    const l = e.lines[c];
    // a deleted file, and the lines before the first hunk, have nowhere to go
    if (l.at == 0 or e.file.change == .deleted) return;
    const arena = s.buildArena();
    const path = try git_status.pathOf(fr, arena, e.file);
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}", .{ path, l.at }) });
}

fn row(s: *core.State, fr: *Frame, e: *const git_diffs.Entry, i: usize, selected: bool, tab_id: ui.panels.Panel.Id) core.Error!core.Signal {
    const l = e.lines[i];
    const box = try beginLine(s, fr, l, tab_id, i, selected);
    if (l.kind == .hunk) try git_rows.hunkButtons(fr, s, e.file.group, tab_id, i);
    return endLine(s, box);
}

/// Begins the row of the diff's line `l`, the `i`th of tab `tab_id`: its
/// numbers on each side and its text; what is built until `endLine` goes
/// after them (a hunk's buttons).
pub fn beginLine(s: *core.State, fr: *Frame, l: diff.Line, tab_id: ui.panels.Panel.Id, i: usize, selected: bool) core.Error!*core.Box {
    const fs = s.top(.font_size);
    const arena = s.buildArena();
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##diff_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    _ = try s.push(.text_padding, fs * 0.25);
    // the numbers in columns of their own, so that the lines align
    for ([_]?u32{ l.old, l.new }) |num| {
        _ = try s.setNext(.pref_width, .px(fs * 3.5, 1));
        _ = try s.setNext(.text_alignment, .right);
        _ = try s.setNextTag("weak");
        _ = try s.setNext(.font, fr.fonts.code);
        _ = try ui.widgets.label(s, if (num) |x| try arena.print("{d}", .{x}) else "");
    }
    _ = try s.spacer(.px(fs * 0.5, 1));
    const mark: []const u8, const tag: []const u8 = switch (l.kind) {
        .added => .{ "+", "good" },
        .removed => .{ "-", "bad" },
        .context => .{ " ", "" },
        .hunk => .{ "", "neutral" },
        .header, .note => .{ "", "weak" },
    };
    // tabs drawn as four spaces
    const shown = try std.mem.replaceOwned(u8, arena, l.text, "\t", "    ");
    if (tag.len != 0) _ = try s.pushTag(tag);
    const color = try s.colorFromName("text");
    if (tag.len != 0) _ = s.popTag();
    _ = try s.setNext(.pref_width, .textDim(1, 1));
    _ = try s.setNext(.font, fr.fonts.code);
    const text = try s.buildBoxFromString(flag.draw_text | flag.disable_text_trunc, "##text");
    var list: draw.FStrList = .empty;
    try list.push(arena, .{ .string = try std.mem.concat(arena, u8, &.{ mark, shown }), .params = .{ .font = fr.fonts.code, .raster_flags = text.text_raster_flags, .color = color, .size = text.font_size } });
    try s.equipDisplayFstrs(text, &list);
    return box;
}

/// Ends the row `beginLine` began; its signal.
pub fn endLine(s: *core.State, box: *core.Box) core.Signal {
    _ = s.pop(.text_padding);
    _ = s.pop(.parent);
    return s.signalFromBox(box);
}
