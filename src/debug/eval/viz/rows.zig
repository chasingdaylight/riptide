//! Rows: those of a window of visual rows, made only for the rows in it,
//! and whether a row expands or can be edited. Ported from the RAD
//! Debugger's `eval_visualization/eval_visualization_core.c` ("Row
//! Building") at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore vnum vidx irtree

const std = @import("std");
const core = @import("../core.zig");
const viz = @import("core.zig");
const coords = @import("coords.zig");
const type_info = @import("type_info.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const View = @import("View.zig");
const Error = core.Error;
const Eval = core.Eval;
const Key = viz.Key;
const Range = core.Range;
const BlockRangeList = viz.BlockRangeList;
const WindowedRow = viz.WindowedRow;

/// `ev_windowed_row_list_from_block_range_list`: the rows of the visual
/// rows `vnum_range` (from 1), each block's evaluated only for its rows in
/// the window.
pub fn windowedFromBlockRanges(c: *Ctx, a: Allocator, view: *View, list: *const BlockRangeList, vnum_range: Range) Error!viz.WindowedRowList {
    _ = view;
    var rows: std.ArrayList(WindowedRow) = .empty;
    var out: viz.WindowedRowList = .{};
    var base_vnum: u64 = 1;
    for (list.items) |n| {
        const block = n.block;
        const visual_rows = n.range.len();
        const global: Range = .{ .min = base_vnum, .max = base_vnum + visual_rows };

        // how much of the block is before and after the window
        var skipped: u64 = 0;
        var chopped: u64 = 0;
        if (vnum_range.min > global.min) skipped = @min(vnum_range.min - global.min, visual_rows);
        if (vnum_range.max < global.max) chopped = @min(global.max - vnum_range.max, visual_rows);
        const windowed: Range = .{ .min = n.range.min + skipped, .max = n.range.max -| chopped };

        base_vnum += visual_rows;
        out.count_before_visual += skipped;
        if (visual_rows != 0 and skipped != 0) {
            if (block.viz_expand_info.single_item) {
                if (skipped >= visual_rows) out.count_before_semantic += 1;
            } else {
                out.count_before_semantic += skipped;
            }
        }
        if (windowed.max <= windowed.min) continue;

        // a single item or the root is one row; else a row per evaluation
        if (block.viz_expand_info.single_item or block.parent.isNil()) {
            try rows.append(a, .{
                .visual_size_skipped = skipped,
                .visual_size_chopped = chopped,
                .row = .{
                    .block = block,
                    .key = Key.make(block.key.hash(), 1),
                    .visual_size = if (block.viz_expand_info.single_item) block.row_count - (skipped + chopped) else 1,
                    .edit_string = block.string,
                    .eval = block.eval,
                },
            });
            continue;
        }
        const results = try a.alloc(Eval, @intCast(windowed.len()));
        @memset(results, .nil);
        try block.type_expand_rule.range(c, a, block.type_expand_info.user_data, block.eval, block.filter, windowed, results);
        for (results, 0..) |e, idx| {
            const child_num = n.range.min + skipped + idx + 1;
            try rows.append(a, .{ .row = .{
                .block = block,
                .key = Key.make(block.key.hash(), block.idFromNum(child_num)),
                .visual_size = 1,
                .edit_string = e.string,
                .eval = e,
            } });
        }
    }
    out.rows = try rows.toOwnedSlice(a);
    return out;
}

/// `ev_row_from_num`: row `num`, or a nil row.
pub fn rowFromNum(c: *Ctx, a: Allocator, view: *View, list: *const BlockRangeList, num: u64) Error!viz.Row {
    const vidx = coords.vnumFromNum(list, num);
    const rows = try windowedFromBlockRanges(c, a, view, list, .{ .min = vidx, .max = vidx + 1 });
    if (rows.rows.len != 0) return rows.rows[0].row;
    return .{};
}

/// `ev_rows_from_num_range`: the rows `num_range.min` through
/// `num_range.max`, both included.
pub fn rowsFromNumRange(c: *Ctx, a: Allocator, view: *View, list: *const BlockRangeList, num_range: Range) Error!viz.WindowedRowList {
    const vnum_range: Range = .{ .min = coords.vnumFromNum(list, num_range.min), .max = coords.vnumFromNum(list, num_range.max) + 1 };
    return windowedFromBlockRanges(c, a, view, list, vnum_range);
}

/// `ev_row_is_expandable`: never the root row.
pub fn rowIsExpandable(c: *Ctx, rules: *const viz.ExpandRuleTable, row: *const viz.Row) Error!bool {
    if (Key.root().eql(row.block.key)) return false;
    return type_info.evalIsExpandable(c, rules, row.eval);
}

/// `ev_row_is_editable`.
pub fn rowIsEditable(c: *Ctx, row: *const viz.Row) Error!bool {
    return type_info.typeKeyIsEditable(c, row.eval.irtree.type_key);
}
