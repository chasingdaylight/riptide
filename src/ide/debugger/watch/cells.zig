//! A watch table's rows and cells, without a window: which cells a row has
//! and how wide (an expression and its value, a query's name alone, the
//! row that adds a watch, a call stack's frame), and what each says (the
//! expression, its value, or its messages) and whether it can be edited.
//! Ported from the RAD Debugger's `src/raddbg/raddbg_views.c`
//! (`rd_watch_row_info_from_row`, `rd_info_from_watch_row_cell`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools,
//! for the rows RIPTIDE's collections make: the reference's configuration
//! and entity rows, table lenses, visualizer cells and value editing are
//! not here.
// cspell:ignore irtree

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const collections = @import("../collections.zig");
const Evaluator = @import("../Evaluator.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const viz = eval.viz.core;
const Error = core.Error;

/// `RD_WatchCellKind`.
pub const Kind = enum { eval, call_stack_frame };

/// `RD_WatchCellFlags`, those RIPTIDE's rows use.
pub const Flags = struct {
    /// Shows the expression.
    expr: bool = false,
    /// Shows no value.
    no_eval: bool = false,
    /// Indented by the row's depth, with the expander.
    indented: bool = false,
    can_edit: bool = false,
};

/// `RD_WatchCell`.
pub const Cell = struct {
    kind: Kind = .eval,
    flags: Flags = .{},
    eval: core.Eval = .nil,
    /// The share of the table's width.
    pct: f32 = 0,
};

/// `RD_WatchRowInfo`.
pub const RowInfo = struct {
    cells: []Cell = &.{},
    can_expand: bool = false,
    expr_is_editable: bool = false,
    /// The row of the project's watch expressions it is: its index, or
    /// `collections.new_row_id` for the row that adds one; null elsewhere.
    watch: ?u64 = null,
    /// The frame of a call stack it is, from 0.
    frame: ?u64 = null,
};

/// The type of `key`.
fn typeOf(c: *eval.Ctx, key: core.TypeKey) Error!*const core.Type {
    return eval.types.cache.typeFromKey(c, key);
}

/// `rd_watch_row_info_from_row`, in `a`.
pub fn rowInfo(c: *eval.Ctx, a: Allocator, rules: *const viz.ExpandRuleTable, row: *const viz.Row) Error!RowInfo {
    var info: RowInfo = .{ .can_expand = try eval.viz.rows.rowIsExpandable(c, rules, row) };
    const block = row.block;
    const block_is_root = block.parent.isNil();
    const block_type_key = try eval.types.ops.unwrap(c, block.eval.irtree.type_key, eval.types.ops.Unwrap.meta);
    const block_type = try typeOf(c, block_type_key);
    const is_set = block_type.kind == .set;

    if (block_type.flags & core.TypeFlag.editable_children != 0 or (row.eval.key.eql(.zero) and row.eval.expr.isNil())) info.expr_is_editable = true;
    if (!block_is_root and is_set and std.mem.eql(u8, block_type.name, "watches")) {
        const id = row.key.child_id;
        info.watch = if (id == collections.new_row_id) id else id -| 1;
    }
    if (!block_is_root and is_set and std.mem.eql(u8, block_type.name, "call_stack")) {
        const num = block.numFromId(row.key.child_id);
        if (num >= 1) info.frame = num - 1;
    }

    var cells: std.ArrayList(Cell) = .empty;
    const query_row = row.eval.space.kind == Evaluator.space_kind.meta_query;
    const new_watch_row = info.watch == collections.new_row_id and row.eval.expr.isNil();
    if (query_row or new_watch_row) {
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true }, .eval = row.eval, .pct = 1 });
    } else if (info.frame != null) {
        // the selected frame's mark, the frame's function and address, its module
        info.can_expand = false;
        try cells.append(a, .{ .kind = .call_stack_frame, .eval = row.eval, .pct = 0.05 });
        try cells.append(a, .{ .eval = try eval.bundles.evalWrap(c, row.eval, "$.address"), .pct = 0.75 });
        try cells.append(a, .{ .eval = try eval.bundles.evalWrap(c, row.eval, "$.module"), .pct = 0.20 });
    } else {
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true }, .eval = row.eval, .pct = 0.35 });
        try cells.append(a, .{ .eval = row.eval, .pct = 0.65 });
    }
    for (cells.items) |*cell| {
        if (cell.kind == .eval and cell.flags.expr and cell.flags.no_eval and info.expr_is_editable) cell.flags.can_edit = true;
    }
    info.cells = cells.items;
    return info;
}

/// What a cell says (`RD_WatchRowCellInfo`, as text).
pub const Text = struct {
    expr: []const u8 = "",
    value: []const u8 = "",
    /// `value` is the evaluation's messages.
    is_error: bool = false,
};

/// The most bytes of a value string.
pub const value_cap = 1024;

/// `rd_info_from_watch_row_cell`, in `a`.
pub fn cellText(c: *eval.Ctx, a: Allocator, row: *const viz.Row, cell: *const Cell, params: *const viz.StringParams) Error!Text {
    var out: Text = .{};
    if (cell.kind != .eval) return out;
    const e = cell.eval;

    // errors
    if (e.msgs.max_kind != .null and !cell.flags.no_eval) {
        var parts: std.ArrayList(u8) = .empty;
        var it = e.msgs.first;
        while (it) |m| : (it = m.next) {
            try parts.appendSlice(a, m.text);
            if (m.next != null) try parts.append(a, ' ');
        }
        out.value = parts.items;
        out.is_error = true;
        return out;
    }

    var expr_string: []const u8 = "";
    if (cell.flags.expr) {
        expr_string = e.string;
        // a simpler string for a member or an element of an expansion
        const block_type = try typeOf(c, row.block.eval.irtree.type_key);
        if (!e.parent_key.eql(.zero) and block_type.flags & core.TypeFlag.editable_children == 0 and e.msgs.max_kind == .null) {
            var notable = e.expr;
            while (true) switch (notable.kind) {
                .address, .deref, .cast => notable = notable.last,
                .ref => notable = notable.ref,
                else => break,
            };
            switch (notable.kind) {
                .array_index => expr_string = try a.print("[{s}]", .{try eval.expr.toString(c, a, notable.last, "")}),
                .member_access => {
                    const name = notable.first.next.string;
                    if (name.len != 0) expr_string = try a.print(".{s}", .{name});
                },
                else => {},
            }
        }
    }
    var value: []const u8 = "";
    if (!cell.flags.no_eval) {
        // the debugger's own strings, without quotes
        var p = params.*;
        const k = e.space.kind;
        if (k == Evaluator.space_kind.meta_query or k == Evaluator.space_kind.meta_call_stack) p.flags |= viz.StringFlag.disable_string_quotes | viz.StringFlag.disable_addresses;
        // a thread's registers in hexadecimal
        if (k == Evaluator.space_kind.registers) p.radix = 16;
        value = try eval.viz.string_iter.valueStringFromEval(c, a, &p, e, value_cap);
    }
    if (cell.flags.no_eval) {
        out.value = expr_string;
    } else {
        out.expr = expr_string;
        out.value = value;
    }
    return out;
}
