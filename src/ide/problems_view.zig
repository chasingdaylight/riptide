//! The Problems view: the errors, warnings and notes of the project's last
//! build, a row each with its severity, its place and its message; a click
//! on a row, or Return on the selected one, goes to its place
//! (`find_code_location`). Rows as the Files view's.

const std = @import("std");
const problems = @import("problems.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const Context = ui.panels.View.Context;

pub const name = "problems";

/// A Problems tab's scrolling and selected row.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
    /// The problem gone to last that the cursor was put on.
    shown: ?usize = null,
};

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const all = try problems.list(fr);
    if (all.len == 0) return text_view.message(ctx, "No problems.");
    const st = try ctx.state(TabState);
    const row_h = @floor(s.top(.font_size) * 2.2);
    const n: i64 = @intCast(all.len);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    // the row of the problem gone to is selected
    const now = problems.current(fr);
    if (now != st.shown) {
        st.shown = now;
        if (now) |i| st.cursor[1] = @intCast(i + 1);
    }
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
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const c = chosen orelse return;
    problems.choose(fr, c);
    try fr.queue.push("find_code_location", .{ .string = try problems.location(s.buildArena(), all[c]) });
}

/// The row of `p`: its severity, its file's name, line and column, and its
/// message.
fn row(s: *core.State, fr: *Frame, p: problems.Problem, selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
    const fs = s.top(.font_size);
    const arena = s.buildArena();
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##problem_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.push(.text_padding, fs * 0.5);
    defer _ = s.pop(.text_padding);
    _ = try s.push(.pref_width, .textDim(1, 1));
    defer _ = s.pop(.pref_width);
    _ = try s.setNextTag(switch (p.severity) {
        .@"error" => "bad",
        .warning => "neutral",
        .note => "weak",
    });
    _ = try ui.widgets.label(s, @tagName(p.severity));
    _ = try s.setNextTag("weak");
    _ = try ui.widgets.label(s, try arena.print("{s}:{d}:{d}", .{ shortPath(fr, p.path), p.line, p.column }));
    _ = try ui.widgets.label(s, if (p.source.len == 0) p.message else try arena.print("{s} [{s}]", .{ p.message, p.source }));
    return s.signalFromBox(box);
}

/// `path` from the project's folder when it is inside it.
fn shortPath(fr: *const Frame, path: []const u8) []const u8 {
    const proj = &(fr.projects.current orelse return path);
    const root = std.mem.trimEnd(u8, proj.root, "/\\");
    if (root.len == 0 or path.len <= root.len + 1) return path;
    if (!std.ascii.eqlIgnoreCase(path[0..root.len], root)) return path;
    if (path[root.len] != '\\' and path[root.len] != '/') return path;
    return path[root.len + 1 ..];
}
