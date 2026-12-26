//! The Files view: the project's folder as a tree, folders first, each row
//! indented by its depth with a line at each level, a folder's row with
//! its expander; a click on a folder opens or closes it, and one on a file
//! opens it in a text tab. Hidden and ignored entries are grayed, or left
//! out (`toggle_ignored_files`); a file with an error or a warning among
//! the problems, and the folders above it, are in the problem's color. A
//! query row above the rows filters them by name, renames, or names a new
//! file or folder; a right click opens the menu of `file_actions.zig`.
//! The folder is read again when the IDE writes a file and when the
//! window is activated, which shows files written since, by RIPTIDE or
//! another program.
//!
//! The rows after the indentation and expander of `rd_cell`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; each name after the icon of
//! `rd_title_fstrs_from_file_path`.

const std = @import("std");
const file_actions = @import("file_actions.zig");
const problems = @import("problems.zig");
const query_bar = @import("query_bar.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const Tree = @import("../project/Tree.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const core = ui.core;
const flag = core.box_flag;
const Context = ui.panels.View.Context;
const Problem = problems.Problem;

pub const name = "files";

const menu_key = "files_menu";

/// A Files tab's scrolling, selected row, query and filter.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
    query: query_bar.Query = .{},
    filter_buf: [64]u8 = undefined,
    filter_len: usize = 0,
    /// Hidden and ignored entries are shown, grayed.
    show_ignored: bool = true,

    pub fn filter(self: *const TabState) []const u8 {
        return self.filter_buf[0..self.filter_len];
    }

    fn setFilter(self: *TabState, text: []const u8) void {
        const n = @min(text.len, self.filter_buf.len);
        @memcpy(self.filter_buf[0..n], text[0..n]);
        self.filter_len = n;
    }

    pub fn options(self: *const TabState) Tree.Options {
        return .{ .show_ignored = self.show_ignored, .filter = self.filter() };
    }
};

/// The row selected in a Files tab, if one is.
pub fn selected(fr: *Frame, arena: Allocator, io: Io, st: *const TabState) Allocator.Error!?Tree.Row {
    const rows = try (try fr.projects.get(io)).tree.rows(arena, io, st.options());
    if (st.cursor[1] < 1 or st.cursor[1] > rows.len) return null;
    return rows[@intCast(st.cursor[1] - 1)];
}

/// Builds the view: the query row while it is open, then a row a folder
/// or file, in a list that scrolls, by its bar or the wheel, and whose
/// selected row the arrows move and Return opens or closes while the panel
/// has the focus.
pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const io = fr.io orelse return;
    const arena = s.buildArena();
    const st = try ctx.state(TabState);
    const fs = s.top(.font_size);
    const row_h = @floor(fs * 2.2);
    var dim = ctx.rect.size();
    const q = &st.query;
    if (q.open and !ctx.preview) {
        const query_h = s.topPxHeight();
        _ = try s.push(.focus_active, .on);
        if (s.isFocusActive() and !q.contents_focused) fr.text_edit_mode = true;
        _ = s.pop(.focus_active);
        try answer(fr, ctx.tab.id, st, try query_bar.build(s, q, .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = dim.x, .y = query_h } }, fr.fonts.main, fr.fonts.code));
        _ = try s.spacer(.px(query_h, 1));
        dim.y = @max(0, dim.y - query_h);
    }
    const project = try fr.projects.get(io);
    const rows = try project.tree.rows(arena, io, st.options());
    if (project.tree.root.failed) {
        _ = try s.setNext(.pref_height, .px(row_h, 1));
        _ = try s.setNext(.text_padding, fs);
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, "This folder cannot be read.");
        dim.y = @max(0, dim.y - row_h);
    }
    const marks = try marksOf(fr, arena, io);
    const n: i64 = @intCast(rows.len);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = dim,
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    // the scroll offset settles toward its index
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const sig = try row(s, rows[index], try marks.of(arena, rows[index]), i + 1 == st.cursor[1], ctx.tab.id, i);
        pressed = pressed or sig.pressed() or sig.rightClicked();
        if (sig.clicked()) chosen = index;
        // a right click selects the row and opens the menu on it
        if (sig.rightClicked()) {
            st.cursor[1] = i + 1;
            s.ctxMenuOpen(.fromString(.zero, menu_key), sig.box.key, s.mouse.sub(sig.box.rect.min));
        }
    }
    sl.end(s);
    try buildMenu(fr, s);
    // a press on a row focuses the panel, as one on a view does
    if (pressed) {
        q.contents_focused = true;
        try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    }
    const r = rows[chosen orelse return];
    if (r.node.is_dir) {
        r.node.open = !r.node.open;
        return;
    }
    try fr.queue.push("open", .{ .string = r.path });
}

fn buildMenu(fr: *Frame, s: *core.State) core.Error!void {
    if (try s.beginCtxMenu(.fromString(.zero, menu_key))) {
        _ = try s.push(.pref_width, s.em(40, 1));
        _ = try s.pushTag("implicit");
        defer {
            _ = s.popTag();
            _ = s.pop(.pref_width);
        }
        try ui.panels.menus.cmdListButtons(&fr.panel_frame, s, &file_actions.menu, &file_actions.menu_codepoints, &.{});
    }
    try s.endCtxMenu();
}

/// Does what the query's row asked: the filter follows what is typed, and
/// Return gives the rows the keyboard; the other kinds run their command.
fn answer(fr: *Frame, tab: u64, st: *TabState, outcome: query_bar.Outcome) Allocator.Error!void {
    const q = &st.query;
    if (q.kind == .filter) switch (outcome) {
        .none => {},
        .changed => st.setFilter(q.text()),
        .accepted => q.contents_focused = true,
        .canceled => {
            st.setFilter("");
            q.close();
        },
    } else switch (outcome) {
        .none, .changed => {},
        .canceled => q.close(),
        .accepted => {
            try fr.queue.push(@tagName(q.kind), .{ .tab = tab, .string = q.text() });
            q.close();
        },
    }
}

/// What the rows are marked with, from the problems.
pub fn marksOf(fr: *Frame, arena: Allocator, io: Io) Allocator.Error!Marks {
    const project = try fr.projects.get(io);
    return .{ .root = try fr.projects.absolute(arena, io, project.tree.root_path), .root_path = project.tree.root_path, .problems = try problems.list(fr) };
}

/// What a row is marked with: the worst problem in it, as a tag.
pub const Marks = struct {
    root: []const u8,
    root_path: []const u8,
    problems: []const Problem,

    pub fn of(m: Marks, arena: Allocator, r: Tree.Row) Allocator.Error!?[]const u8 {
        const rel = if (m.root_path.len == 0 or std.mem.eql(u8, m.root_path, ".")) r.path else r.path[@min(r.path.len, m.root_path.len + 1)..];
        const abs = try Io.Dir.path.join(arena, &.{ m.root, rel });
        var tag: ?[]const u8 = null;
        for (m.problems) |p| {
            if (p.severity == .note) continue;
            const in = if (r.node.is_dir)
                p.path.len > abs.len and std.ascii.eqlIgnoreCase(p.path[0..abs.len], abs) and (p.path[abs.len] == '\\' or p.path[abs.len] == '/')
            else
                std.ascii.eqlIgnoreCase(p.path, abs);
            if (!in) continue;
            if (p.severity == .@"error") return "bad";
            tag = "neutral";
        }
        return tag;
    }
};

/// The row of `r`: its indentation, its expander or the room of one, and
/// its name, grayed where it is hidden or ignored, in `mark`'s color where
/// it has one; whether it was clicked.
fn row(s: *core.State, r: Tree.Row, mark: ?[]const u8, is_selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
    const fs = s.top(.font_size);
    if (is_selected) _ = try s.setNextTag("pop") else if (!r.node.is_dir) _ = try s.setNextTag("weak");
    _ = try s.setNext(.child_layout_axis, .x);
    // the row and all in it
    const faded = r.node.hidden or r.node.ignored;
    if (faded) _ = try s.push(.transparency, 0.5);
    defer if (faded) {
        _ = s.pop(.transparency);
    };
    const background = if (is_selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##file_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    // the text in the problem's color
    if (mark) |m| _ = try s.pushTag(m);
    defer if (mark != null) {
        _ = s.popTag();
    };
    _ = try s.spacer(.px(fs * 0.5, 1));
    for (0..r.depth) |_| {
        _ = try s.setNext(.flags, flag.draw_side_left);
        _ = try s.spacer(s.em(1, 1));
    }
    _ = try s.setNext(.pref_width, s.em(1.5, 1));
    _ = try s.setNext(.text_alignment, .center);
    _ = try s.setNext(.flags, flag.draw_side_left);
    if (r.node.is_dir) {
        _ = try ui.icons.label(s, if (r.expanded) .down_caret else .right_caret);
    } else _ = try ui.widgets.label(s, "");
    // the icon of `rd_title_fstrs_from_file_path`
    _ = try s.setNextTag("weak");
    _ = try s.setNext(.pref_width, s.em(1.5, 1));
    _ = try s.setNext(.text_alignment, .center);
    _ = try ui.icons.label(s, if (r.node.is_dir) .folder_closed_filled else .file_outline);
    _ = try s.setNext(.pref_width, .textDim(1, 1));
    _ = try ui.widgets.label(s, try s.buildArena().print("{s}{s}", .{ r.node.name, if (r.node.is_dir) "/" else "" }));
    return s.signalFromBox(box);
}
