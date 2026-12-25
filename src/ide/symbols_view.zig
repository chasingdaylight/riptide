//! The Symbols view: the outline of the file the text tab that last had the
//! focus shows (`assist/outline.zig`), a row each with its kind and name,
//! indented by how deep it is; a click on a row, or Return on the selected
//! one, goes to it (`find_code_location`). Rows as the Problems view's.

const std = @import("std");
const ask = @import("assist/ask.zig");
const outline = @import("assist/outline.zig");
const lsp = @import("../lsp/__root__.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const nav = @import("rstd").lsp.navigation;
const Context = ui.panels.View.Context;

pub const name = "symbols";

/// A Symbols tab's scrolling and selected row.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
};

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const doc = outline.documentShown(fr) orelse return text_view.message(ctx, "No file is shown.");
    try outline.follow(fr, s.buildArena(), doc);
    const all = fr.assist.outline.symbols;
    if (all.len == 0) return text_view.message(ctx, if (ask.serverOf(fr, doc) == null) "No language server runs for this file." else "No symbols.");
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
        const sig = try row(s, all[index], i + 1 == st.cursor[1], ctx.tab.id, i);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const c = chosen orelse return;
    const arena = s.buildArena();
    const off = try lsp.positions.offsetAt(arena, &doc.buf, all[c].range.start);
    const line = doc.buf.lineOf(off);
    const column = off - doc.buf.lineStart(line);
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:{d}", .{ doc.path, line + 1, column + 1 }) });
}

/// The row of `sym`: its kind, then its name and detail, indented by its
/// depth.
fn row(s: *core.State, sym: nav.Symbol, selected: bool, tab_id: ui.panels.Panel.Id, i: i64) core.Error!core.Signal {
    const fs = s.top(.font_size);
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##symbol_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.spacer(s.em(1.5 * @as(f32, @floatFromInt(sym.depth)), 1));
    _ = try s.push(.text_padding, fs * 0.5);
    defer _ = s.pop(.text_padding);
    _ = try s.push(.pref_width, .textDim(1, 1));
    defer _ = s.pop(.pref_width);
    _ = try s.setNextTag("weak");
    _ = try ui.widgets.label(s, kindName(sym.kind));
    _ = try ui.widgets.label(s, sym.name);
    if (sym.detail.len != 0) {
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, sym.detail);
    }
    return s.signalFromBox(box);
}

/// The kind's name as a row shows it.
fn kindName(kind: ?nav.SymbolKind) []const u8 {
    return std.enums.tagName(nav.SymbolKind, kind orelse return "symbol") orelse "symbol";
}
