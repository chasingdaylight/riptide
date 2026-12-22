//! The boundaries between a watch table's cells: dragged, they share a
//! row's room differently, for the rows of its kind (`RowInfo.style`), and
//! a double click gives back the shares it had by default. Each table keeps
//! its shares in its tab's settings, a setting per kind of row, as the
//! reference keeps them in its view's. Ported from the "build boundaries"
//! part of `rd_view_ui` (`src/raddbg/raddbg_core.c`) and the widths of
//! `rd_watch_row_info_from_row` (`take_pct`, "normalize all cell widths",
//! `src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.
// cspell:ignore Wyhash

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const cells = @import("cells.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const flag = core.box_flag;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Panel.Tab;

/// The least share a cell is dragged to.
const min_pct = 0.05;

/// The shares of `info`'s cells kept in `tab`'s settings, if any, made to
/// sum to one (`take_pct` and "normalize all cell widths").
pub fn apply(info: *cells.RowInfo, tab: *const Tab) void {
    if (info.style.len == 0) return;
    const kept = tab.setting(info.style) orelse return;
    var it = std.mem.tokenizeScalar(u8, kept, ' ');
    var sum: f32 = 0;
    for (info.cells) |*cell| {
        if (cell.em != 0) continue;
        const text = it.next() orelse break;
        const v = std.fmt.parseFloat(f32, text) catch continue;
        if (v > 0 and v <= 1) cell.pct = v;
    }
    for (info.cells) |cell| sum += if (cell.em != 0) 0 else cell.pct;
    if (@abs(sum - 1) <= 0.01) return;
    if (sum <= 0) sum = 1;
    for (info.cells) |*cell| cell.pct /= sum;
}

/// What a row's cells are, for rows to share boundaries: their kinds and
/// default shares (`rd_id_from_watch_cell`).
fn topology(info: *const cells.RowInfo) u64 {
    var h: std.hash.Wyhash = .init(info.cells.len);
    for (info.cells) |cell| {
        h.update(std.mem.asBytes(&cell.kind));
        h.update(std.mem.asBytes(&cell.default_pct));
        h.update(std.mem.asBytes(&cell.em));
    }
    return h.final();
}

/// The room the shares of `info`'s cells divide, of `width` pixels.
pub fn room(info: *const cells.RowInfo, width: f32, font_size: f32) f32 {
    var fixed: f32 = 0;
    for (info.cells) |cell| fixed += @floor(cell.em * font_size);
    return @max(0, width - fixed);
}

/// The boundaries of the rows in view, `infos` from the first, each row
/// `row_h` high and `width` wide; built before the rows' cells so that
/// they take a press at their edges first.
pub fn build(ctx: Context, infos: []const cells.RowInfo, keys: []const u64, row_h: f32, width: f32) core.Error!void {
    var start: usize = 0;
    var idx: usize = 1;
    while (idx <= infos.len) : (idx += 1) {
        if (idx < infos.len and topology(&infos[idx]) == topology(&infos[idx - 1])) continue;
        try group(ctx, &infos[idx - 1], keys[idx - 1], @as(f32, @floatFromInt(start)) * row_h, @as(f32, @floatFromInt(idx)) * row_h, width);
        start = idx;
    }
}

/// The boundaries of a run of rows like `info`, from `y0` to `y1`.
fn group(ctx: Context, info: *const cells.RowInfo, row_key: u64, y0: f32, y1: f32, width: f32) core.Error!void {
    const s = ctx.ui;
    const fs = s.top(.font_size);
    const shared = room(info, width, fs);
    var x: f32 = 0;
    for (info.cells, 0..) |cell, i| {
        x += if (cell.em != 0) @floor(cell.em * fs) else cell.pct * shared;
        if (i + 1 >= info.cells.len) break;
        const next = info.cells[i + 1];
        if (cell.em != 0 or next.em != 0 or info.style.len == 0) continue;
        _ = try s.pushRect(.{ .min = .{ .x = x - fs * 0.4, .y = y0 }, .max = .{ .x = x + fs * 0.4, .y = y1 } });
        defer _ = s.popRect();
        _ = try s.setNext(.hover_cursor, .left_right);
        const box = try s.buildBoxFromPrint(flag.clickable, "###watch_boundary_{x}_{d}", .{ row_key, i });
        const sig = s.signalFromBox(box);
        if (!sig.dragging()) continue;
        if (sig.pressed()) {
            const v: [2]f32 = .{ cell.pct, next.pct };
            try s.storeDragData(std.mem.asBytes(&v));
        }
        const pre = std.mem.bytesToValue([2]f32, try s.dragData(@sizeOf([2]f32)));
        if (shared <= 0) continue;
        var post: [2]f32 = .{ (pre[0] * shared + s.dragDelta().x) / shared, (pre[1] * shared - s.dragDelta().x) / shared };
        if (post[0] < min_pct) post = .{ min_pct, pre[0] + pre[1] - min_pct };
        if (post[1] < min_pct) post = .{ pre[0] + pre[1] - min_pct, min_pct };
        if (sig.doubleClicked()) {
            const sum = cell.default_pct + next.default_pct;
            post = .{ (pre[0] + pre[1]) * cell.default_pct / sum, (pre[0] + pre[1]) * next.default_pct / sum };
            s.killAction();
        }
        try keep(ctx, info, i, post);
    }
}

/// The shares of `info`'s cells, those of cells `i` and `i + 1` made
/// `post`, kept in the tab's setting for its kind of row.
fn keep(ctx: Context, info: *const cells.RowInfo, i: usize, post: [2]f32) Allocator.Error!void {
    const a = ctx.ui.buildArena();
    var out: std.ArrayList(u8) = .empty;
    for (info.cells, 0..) |cell, x| {
        if (cell.em != 0) continue;
        const v = if (x == i) post[0] else if (x == i + 1) post[1] else cell.pct;
        if (out.items.len != 0) try out.append(a, ' ');
        // as the reference's `%f`
        try out.print(a, "{d:.6}", .{v});
    }
    try ctx.setSetting(info.style, out.items);
}
