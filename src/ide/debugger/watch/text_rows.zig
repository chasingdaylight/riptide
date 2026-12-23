//! A watch table's rows as text, every row of its tree as the table writes
//! them: for the tests, and for the agents' tools (#462), which open rows
//! down to a depth asked for.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const cells = @import("cells.zig");
const dap_sets = @import("../dap_sets.zig");
const table = @import("table.zig");
const titles = @import("../titles.zig");

const Allocator = std.mem.Allocator;
const Rules = eval.viz.core.ExpandRuleTable;
const View = eval.viz.View;

pub const Row = struct {
    depth: u64,
    expr: []const u8,
    /// The icons before `expr`: a title's.
    icons: []const titles.Icon,
    value: []const u8,
    /// The value's type, as the reference writes it.
    type: []const u8,
    is_error: bool,
    can_expand: bool,
    watch: ?u64,
    frame: ?u64,
    /// A third cell's text: a frame's module.
    third: []const u8,
};

/// The rows of `query` with `view`'s expansions, in `a`.
pub fn of(c: *eval.Ctx, a: Allocator, view: *View, rules: *const Rules, query: []const u8) ![]Row {
    return filtered(c, a, view, rules, query, "");
}

/// The rows of `query` that `filter` keeps.
pub fn filtered(c: *eval.Ctx, a: Allocator, view: *View, rules: *const Rules, query: []const u8, filter: []const u8) ![]Row {
    const list = try rawRows(c, a, view, rules, query, filter, std.math.maxInt(u64));
    return texts(c, a, rules, list.rows);
}

pub const Opened = struct { rows: []Row, truncated: bool };

/// The rows of `query`, each that can be opened opened in `view` down to
/// `depth` levels below the first; at most `max`.
pub fn opened(c: *eval.Ctx, a: Allocator, view: *View, rules: *const Rules, query: []const u8, depth: u64, max: u64) !Opened {
    // each pass opens one level more
    var level: u64 = 0;
    while (level < depth) : (level += 1) {
        const list = try rawRows(c, a, view, rules, query, "", max);
        var changed = false;
        for (list.rows) |*wr| {
            const r = &wr.row;
            if (r.block.depth() -| 1 != level or view.expansionFromKey(r.key)) continue;
            if (!try eval.viz.rows.rowIsExpandable(c, rules, r)) continue;
            if (dap_sets.entryOf(c, r.eval)) |e| if (e.ref == 0) continue;
            try view.setExpansion(r.block.key, r.key, true);
            changed = true;
        }
        if (!changed) break;
    }
    const list = try rawRows(c, a, view, rules, query, "", max);
    return .{ .rows = try texts(c, a, rules, list.rows), .truncated = list.truncated };
}

const Raw = struct { rows: []const eval.viz.core.WindowedRow, truncated: bool };

fn rawRows(c: *eval.Ctx, a: Allocator, view: *View, rules: *const Rules, query: []const u8, filter: []const u8, max: u64) !Raw {
    const t = try table.treeOf(c, a, view, .{ .query = query, .rules = rules, .filter = filter });
    const n = @min(t.count, max);
    const list = try eval.viz.rows.windowedFromBlockRanges(c, a, view, &t.ranges, .{ .min = 1, .max = n + 1 });
    return .{ .rows = list.rows, .truncated = n < t.count };
}

fn texts(c: *eval.Ctx, a: Allocator, rules: *const Rules, rows: []const eval.viz.core.WindowedRow) ![]Row {
    const out = try a.alloc(Row, rows.len);
    for (rows, out) |*wr, *o| {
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
            .type = if (dap_sets.entryOf(c, wr.row.eval)) |e| e.type else try eval.types.string.fromKey(c, a, wr.row.eval.irtree.type_key),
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
