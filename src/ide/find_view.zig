//! The Find Results view: what Find in Files found (`find_in_files.zig`),
//! a row for each file with its count, then a row for each match with its
//! line and column and its line's text, the match marked, and beside it
//! the replacement once one is given; a query row above takes the needle,
//! the replacement or the patterns of the files. A click on a match's row,
//! or Return on the selected one, goes to its place
//! (`find_code_location`), and one on a file's row opens it. Rows as the
//! Problems view's.

const std = @import("std");
const rstd = @import("rstd");
const find_in_files = @import("find_in_files.zig");
const query_bar = @import("query_bar.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const flag = core.box_flag;
const Context = ui.panels.View.Context;
const Find = find_in_files.Find;
const draw = rstd.rgl.drawlist;

pub const name = "find_results";

/// A Find Results tab's scrolling, selected row and query.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
    query: query_bar.Query = .{},
};

/// A row: a file's, or one of its matches'.
pub const Row = struct { file: usize, hit: ?usize };

/// The rows of what was found, in `arena`.
pub fn rows(arena: Allocator, f: *const Find) Allocator.Error![]const Row {
    var out: std.ArrayList(Row) = .empty;
    for (f.files, 0..) |file, i| {
        try out.append(arena, .{ .file = i, .hit = null });
        for (0..file.hits.len) |h| try out.append(arena, .{ .file = i, .hit = h });
    }
    return out.items;
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const st = try ctx.state(TabState);
    const f = &fr.find;
    const arena = s.buildArena();
    const fs = s.top(.font_size);
    const row_h = @floor(fs * 2.2);
    var dim = ctx.rect.size();
    const q = &st.query;
    if (q.open and !ctx.preview) {
        const query_h = s.topPxHeight();
        _ = try s.push(.focus_active, .on);
        if (s.isFocusActive() and !q.contents_focused) fr.text_edit_mode = true;
        _ = s.pop(.focus_active);
        try answer(fr, q, try query_bar.build(s, q, .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = dim.x, .y = query_h } }, fr.fonts.main, fr.fonts.code));
        _ = try s.spacer(.px(query_h, 1));
        dim.y = @max(0, dim.y - query_h);
    }
    // what is searched for, and how
    _ = try s.setNext(.pref_height, .px(row_h, 1));
    _ = try s.setNext(.text_padding, fs * 0.5);
    _ = try s.setNextTag("weak");
    _ = try ui.widgets.label(s, try summary(arena, f));
    dim.y = @max(0, dim.y - row_h);
    const all = try rows(arena, f);
    const n: i64 = @intCast(all.len);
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
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const sig = try row(s, fr, all[index], i + 1 == st.cursor[1], ctx.tab.id, i);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    if (pressed) {
        q.contents_focused = true;
        try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    }
    const r = all[chosen orelse return];
    const file = f.files[r.file];
    const h = r.hit orelse return fr.queue.push("open", .{ .string = file.path });
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:{d}", .{ file.path, file.hits[h].line, file.hits[h].column }) });
}

fn summary(arena: Allocator, f: *const Find) Allocator.Error![]const u8 {
    if (!f.searched) return "Find in Files (Ctrl+Shift+F) searches the project's files.";
    var out: std.ArrayList(u8) = .empty;
    try out.print(arena, "\"{s}\": {d} in {d} files", .{ f.needle.items, f.count, f.files.len });
    if (f.options.match_case) try out.appendSlice(arena, ", case matched");
    if (f.options.whole_word) try out.appendSlice(arena, ", whole words");
    if (f.options.pattern) try out.appendSlice(arena, ", a pattern");
    if (f.include.items.len != 0) try out.print(arena, ", in {s}", .{f.include.items});
    if (f.exclude.items.len != 0) try out.print(arena, ", not in {s}", .{f.exclude.items});
    if (f.replacement) |r| try out.print(arena, "; replaced with \"{s}\"", .{r.items});
    return out.items;
}

/// Does what the query's row asked.
fn answer(fr: *Frame, q: *query_bar.Query, outcome: query_bar.Outcome) Allocator.Error!void {
    switch (outcome) {
        .none, .changed => {},
        .canceled => q.close(),
        .accepted => {
            try find_in_files.answer(fr, q.kind, q.text());
            q.close();
        },
    }
}

/// The row of `r`: a file's path from the project and its count, or a
/// match's line, column and line, the match marked.
fn row(s: *core.State, fr: *Frame, r: Row, selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
    const fs = s.top(.font_size);
    const arena = s.buildArena();
    const f = &fr.find;
    const file = f.files[r.file];
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##find_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.push(.text_padding, fs * 0.25);
    defer _ = s.pop(.text_padding);
    _ = try s.push(.pref_width, .textDim(1, 1));
    defer _ = s.pop(.pref_width);
    const h = r.hit orelse {
        _ = try s.spacer(.px(fs * 0.5, 1));
        _ = try ui.widgets.label(s, shortPath(fr, file.path));
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, try arena.print("{d}", .{file.hits.len}));
        return s.signalFromBox(box);
    };
    const hit = file.hits[h];
    _ = try s.spacer(.px(fs * 2, 1));
    _ = try s.setNextTag("weak");
    _ = try ui.widgets.label(s, try arena.print("{d}:{d}", .{ hit.line, hit.column }));
    _ = try s.spacer(.px(fs * 0.5, 1));
    // the line from its first word, and not too long, as one text
    const lead = std.mem.findNone(u8, hit.text[0..hit.start], " \t") orelse hit.start;
    const parts = [_][]const u8{
        hit.text[@max(lead, hit.start -| 80)..hit.start],
        hit.text[hit.start..hit.end],
        if (f.replacement) |with| with.items else "",
        hit.text[hit.end..@min(hit.text.len, hit.end + 120)],
    };
    const tags = [_][]const u8{ "", if (f.replacement != null) "bad" else "neutral", "good", "" };
    _ = try s.setNext(.font, fr.fonts.code);
    const text = try s.buildBoxFromString(flag.draw_text | flag.disable_text_trunc, "##text");
    var list: draw.FStrList = .empty;
    for (parts, tags) |part, tag| {
        if (part.len == 0) continue;
        if (tag.len != 0) _ = try s.pushTag(tag);
        const color = try s.colorFromName("text");
        if (tag.len != 0) _ = s.popTag();
        try list.push(arena, .{ .string = part, .params = .{ .font = fr.fonts.code, .raster_flags = text.text_raster_flags, .color = color, .size = text.font_size } });
    }
    try s.equipDisplayFstrs(text, &list);
    return s.signalFromBox(box);
}

/// `path` from the project's folder, as the Files view shows it.
fn shortPath(fr: *Frame, path: []const u8) []const u8 {
    const project = fr.projects.current orelse return path;
    const root = project.tree.root_path;
    if (root.len != 0 and std.mem.startsWith(u8, path, root) and path.len > root.len) return path[root.len + 1 ..];
    return path;
}
