//! For the tests: a watch table's rows as text, every row of the tree,
//! as the table writes them.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const cells = @import("../watch/cells.zig");
const table = @import("../watch/table.zig");
const titles = @import("../titles.zig");

const Allocator = std.mem.Allocator;

pub const Row = struct {
    depth: u64,
    expr: []const u8,
    /// The icons before `expr`: a title's.
    icons: []const titles.Icon,
    value: []const u8,
    is_error: bool,
    can_expand: bool,
    watch: ?u64,
    frame: ?u64,
    /// A third cell's text: a frame's module.
    third: []const u8,
};

/// The rows of `query` with `view`'s expansions, in `a`.
pub fn of(c: *eval.Ctx, a: Allocator, view: *eval.viz.View, rules: *const eval.viz.core.ExpandRuleTable, query: []const u8) ![]Row {
    return filtered(c, a, view, rules, query, "");
}

/// The rows of `query` that `filter` keeps.
pub fn filtered(c: *eval.Ctx, a: Allocator, view: *eval.viz.View, rules: *const eval.viz.core.ExpandRuleTable, query: []const u8, filter: []const u8) ![]Row {
    const t = try table.treeOf(c, a, view, .{ .query = query, .rules = rules, .filter = filter });
    const list = try eval.viz.rows.windowedFromBlockRanges(c, a, view, &t.ranges, .{ .min = 1, .max = t.count + 1 });
    const out = try a.alloc(Row, list.rows.len);
    for (list.rows, out) |*wr, *o| {
        const info = try cells.rowInfo(c, a, rules, &wr.row);
        const params: eval.viz.core.StringParams = .{ .flags = eval.viz.core.StringFlag.read_only_display_rules };
        const expr = try cells.cellText(c, a, &wr.row, &info.cells[0], &params);
        const value: cells.Text = if (info.cells.len > 1) try cells.cellText(c, a, &wr.row, &info.cells[1], &params) else .{};
        const third: cells.Text = if (info.cells.len > 2) try cells.cellText(c, a, &wr.row, &info.cells[2], &params) else .{};
        o.* = .{
            .depth = wr.row.block.depth() -| 1,
            .expr = expr.value,
            .icons = expr.icons,
            .value = value.value,
            .is_error = value.is_error,
            .can_expand = info.can_expand,
            .watch = info.watch,
            .frame = info.frame,
            .third = third.value,
        };
    }
    return out;
}

/// The row whose expression is `expr`.
pub fn find(rows: []const Row, expr: []const u8) ?Row {
    for (rows) |r| if (std.mem.eql(u8, r.expr, expr)) return r;
    return null;
}
