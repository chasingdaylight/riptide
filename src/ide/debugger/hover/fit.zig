//! The value hover's width, from what its rows' cells need: each cell's
//! indent, expander and text with its padding, the widest row of each kind
//! giving the table its width, up to `max`, and the cells of each kind
//! their shares of it, the narrower whole first. The reference's hover is
//! 70 ems wide whatever it shows (`rd_window_frame`, d33d0a49); this one
//! is no wider than its rows, and 16 ems at least.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const cells = @import("../watch/cells.zig");
const table = @import("../watch/table.zig");

const Allocator = std.mem.Allocator;
const View = eval.viz.View;
const core = ui.core;
const viz = eval.viz.core;
const Setting = ui.panels.Tab.Setting;

/// The most rows measured.
const max_measured = 64;

/// The least width, in ems, so that a short value is not cramped.
const min_ems = 16;

/// The table's width, and the shares of each kind of row as its tab's
/// settings (`boundaries.apply`).
pub const Fit = struct { width: f32, settings: std.ArrayList(Setting) = .empty };

/// What a kind of row needs: each share cell's width, and the fixed cells'.
const Need = struct { style: []const u8, cells: []f32, fixed: f32 };

/// The width of `string` in the state's font; 0 without a font cache.
fn textWidth(s: *const core.State, string: []const u8) core.Error!f32 {
    const cache = s.font_cache orelse return 0;
    const font = s.top(.font) orelse return 0;
    return (try cache.dimFromString(font, s.top(.font_size), 0, s.top(.tab_size), string)).x;
}

/// What `cell` of `row` needs, as `table.build` lays it out.
fn cellNeed(c: *eval.Ctx, s: *const core.State, a: Allocator, row: *const viz.Row, cell: *const cells.Cell) core.Error!f32 {
    const fs = s.top(.font_size);
    var w: f32 = 0;
    if (cell.flags.indented) w += @as(f32, @floatFromInt(row.block.depth() -| 1)) * fs + @floor(fs * 2);
    if (cell.flags.toggle) return w + fs * 3;
    if (cell.kind == .call_stack_frame) return w + fs * 2;
    const t = try cells.cellText(c, a, row, cell, &.{ .flags = viz.StringFlag.read_only_display_rules });
    if (t.expr.len != 0) w += try textWidth(s, t.expr) + fs;
    return w + try textWidth(s, t.value) + fs;
}

/// The fit of the first rows of `tree`, built as `table.build` builds
/// them, no wider than `max`.
pub fn of(c: *eval.Ctx, s: *const core.State, a: Allocator, view: *View, opts: table.Options, tree: *const table.Tree, max: f32) core.Error!Fit {
    const fs = s.top(.font_size);
    const bar = @floor(fs * 1.5);
    const n = @min(tree.count, max_measured);
    const list = try eval.viz.rows.windowedFromBlockRanges(c, a, view, &tree.ranges, .{ .min = 1, .max = n + 1 });
    var needs: std.ArrayList(Need) = .empty;
    for (list.rows) |*wr| {
        const info = try cells.rowInfo(c, a, opts.rules, &wr.row);
        const need = for (needs.items) |*nd| {
            if (std.mem.eql(u8, nd.style, info.style) and nd.cells.len == info.cells.len) break nd;
        } else blk: {
            try needs.append(a, .{ .style = info.style, .cells = try a.alloc(f32, info.cells.len), .fixed = 0 });
            const nd = &needs.items[needs.items.len - 1];
            @memset(nd.cells, 0);
            for (info.cells) |cell| nd.fixed += @floor(cell.em * fs);
            break :blk nd;
        };
        for (info.cells, need.cells) |*cell, *w| {
            if (cell.em != 0) continue;
            w.* = @max(w.*, try cellNeed(c, s, a, &wr.row, cell));
        }
    }

    // the widest row, then each kind's shares of what it leaves
    var width: f32 = 0;
    for (needs.items) |nd| {
        var sum = nd.fixed;
        for (nd.cells) |w| sum += w;
        width = @max(width, sum);
    }
    var out: Fit = .{ .width = @min(max, @max(@floor(min_ems * fs), @ceil(width + bar))) };
    for (needs.items) |nd| {
        if (nd.style.len == 0) continue;
        const room = out.width - bar - nd.fixed;
        if (room <= 0) continue;
        try out.settings.append(a, .{ .name = nd.style, .value = try shares(a, nd.cells, room) });
    }
    return out;
}

/// The shares of `room` for cells needing `need`: the narrower first take
/// what they need, up to an equal part of what is left; as
/// `boundaries.apply` reads them.
fn shares(a: Allocator, need: []const f32, room: f32) Allocator.Error![]const u8 {
    const order = try a.alloc(usize, need.len);
    for (order, 0..) |*o, i| o.* = i;
    std.mem.sort(usize, order, need, struct {
        fn less(ctx: []const f32, x: usize, y: usize) bool {
            return ctx[x] < ctx[y];
        }
    }.less);
    const given = try a.alloc(f32, need.len);
    var left = room;
    for (order, 0..) |i, k| {
        const part = left / @as(f32, @floatFromInt(need.len - k));
        given[i] = if (k + 1 == need.len) left else @min(need[i], part);
        left -= given[i];
    }
    var out: std.ArrayList(u8) = .empty;
    for (given) |g| {
        if (out.items.len != 0) try out.append(a, ' ');
        try out.print(a, "{d:.6}", .{@max(g / room, 0.01)});
    }
    return out.items;
}
