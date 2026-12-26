//! A watch table's rows and cells, without a window: which cells a row has
//! and how wide (an expression and its value, a query's name alone, the
//! row that adds a watch, a call stack's frame, a procedure and its
//! address, a view such as a bitmap), and what each says (the
//! expression, its value, or its messages) and whether it can be edited.
//! Ported from the RAD Debugger's `src/raddbg/raddbg_views.c`
//! (`rd_watch_row_info_from_row`, `rd_info_from_watch_row_cell`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools,
//! for the rows RIPTIDE's collections make: the reference's table lenses
//! are not here.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const debug = @import("../../../debug/__root__.zig");
const breakpoint_commands = @import("../breakpoint_commands.zig");
const cmd_sets = @import("../cmd_sets.zig");
const collections = @import("../collections.zig");
const dap_sets = @import("../dap_sets.zig");
const Evaluator = @import("../Evaluator.zig");
const path_map_commands = @import("../path_map_commands.zig");
const schemas = @import("../schemas.zig");
const ui = @import("../../../ui/__root__.zig");
const snapshot = @import("../snapshot.zig");
const target_commands = @import("../target_commands.zig");
const titles = @import("../titles.zig");
const viz_views = @import("../viz_views/__root__.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const viz = eval.viz.core;
const Error = core.Error;
const Handle = debug.engine.Handle;

/// `RD_WatchCellKind`.
pub const Kind = enum { eval, call_stack_frame, view_ui };

/// `RD_WatchCellFlags`, those RIPTIDE's rows use.
pub const Flags = struct {
    /// Shows the expression.
    expr: bool = false,
    /// Shows no value.
    no_eval: bool = false,
    /// Indented by the row's depth, with the expander.
    indented: bool = false,
    can_edit: bool = false,
    /// An entity's or settings entry's title (`RD_WatchCellFlag_Button` on
    /// such a row).
    title: bool = false,
    /// A boolean of the debugger's own, shown as a switch.
    toggle: bool = false,
};

/// What a button of an entry's row does (`@row_commands`).
pub const Button = enum { launch_and_run, launch_and_step_into, map_source_folder, remove };

/// The bytes a cell's value is in, at most 64 (`cell_vaddr_rng`); null
/// where it has none, or shows a name.
pub fn bytesOf(c: *eval.Ctx, cell: *const Cell) ?core.Range {
    const f = cell.flags;
    if (cell.kind != .eval or cell.button != null or f.expr or f.no_eval or f.toggle or cell.eval.irtree.mode != .offset) return null;
    const lo = cell.eval.value.int;
    return .{ .min = lo, .max = lo +| @min(eval.types.keys.byteSizeFromKey(c, cell.eval.irtree.type_key), 64) };
}

/// `RD_WatchCell`.
pub const Cell = struct {
    kind: Kind = .eval,
    button: ?Button = null,
    flags: Flags = .{},
    eval: core.Eval = .nil,
    /// The share of the table's width left by the cells of fixed width.
    pct: f32 = 0,
    /// The share it has before a boundary is dragged.
    default_pct: f32 = 0,
    /// A fixed width, in ems of the font, instead of a share.
    em: f32 = 0,
};

/// `RD_WatchRowInfo`.
pub const RowInfo = struct {
    cells: []Cell = &.{},
    /// The kind of row whose cells' shares a table keeps
    /// (`cell_style_key`); empty for rows whose shares are fixed.
    style: []const u8 = "",
    can_expand: bool = false,
    expr_is_editable: bool = false,
    /// The row of the project's watch expressions it is: its index, or
    /// `collections.new_row_id` for the row that adds one; null elsewhere.
    watch: ?u64 = null,
    /// The frame of a call stack it is, from 0.
    frame: ?u64 = null,
    /// The thread that frame is of, where it is in a thread's own row.
    frame_thread: ?Handle = null,
    /// The process, thread or module whose own row it is.
    entity: ?Handle = null,
    /// The breakpoint or target whose own row it is.
    cfg: ?snapshot.CfgRef = null,
    /// The command it is.
    command: ?cmd_sets.Kind = null,
    /// The view the row is drawn by (`view_ui_rule`).
    view: ?viz_views.Kind = null,
};

/// Whether an evaluation is in a space of the debugger's own entries.
fn isMeta(kind: u64) bool {
    return kind == Evaluator.space_kind.meta_ctrl_entity or kind == Evaluator.space_kind.meta_cfg or kind == Evaluator.space_kind.meta_dap;
}

/// Whether `space` is a module's `dbg`, the one member of an entity that
/// is edited (#877).
pub fn isDebugInfoPath(space: core.Space) bool {
    return space.kind == Evaluator.space_kind.meta_ctrl_entity and space.u64s[2] == comptime schemas.num(.module, "dbg");
}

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

    if (block_type.flags & core.TypeFlag.editable_children != 0 or (row.eval.key.eql(.zero) and row.eval.expr.isNil() and row.eval.note.len == 0)) info.expr_is_editable = true;
    if (!block_is_root and is_set and std.mem.eql(u8, block_type.name, "watches")) {
        const id = row.key.child_id;
        info.watch = if (id == collections.new_row_id) id else id -| 1;
    }
    if (!block_is_root and is_set and std.mem.eql(u8, block_type.name, "call_stack")) {
        const num = block.numFromId(row.key.child_id);
        if (num >= 1) info.frame = num - 1;
        const s = block.eval.space;
        if (s.kind == Evaluator.space_kind.meta_ctrl_entity) info.frame_thread = snapshot.handleOfSpace(s);
    }

    // an entity's or settings entry's own row, not one of its members
    const space = row.eval.space;
    const row_type = try typeOf(c, row.eval.irtree.type_key);
    const own_row = row_type.kind == .set and schemas.fromName(row_type.name) != null;
    if (own_row and space.kind == Evaluator.space_kind.meta_ctrl_entity and space.u64s[2] == 0) info.entity = snapshot.handleOfSpace(space);
    if (own_row and space.kind == Evaluator.space_kind.meta_cfg and space.u64s[1] == 0) info.cfg = snapshot.cfgOfSpace(space);
    info.command = try cmd_sets.of(c, row.eval);
    info.view = viz_views.kindOf(block.viz_expand_rule.string);

    var cells: std.ArrayList(Cell) = .empty;
    const query_row = space.kind == Evaluator.space_kind.meta_query;
    const new_watch_row = info.watch == collections.new_row_id and row.eval.expr.isNil();
    const value_type = try typeOf(c, try eval.types.ops.unwrap(c, row.eval.irtree.type_key, eval.types.ops.Unwrap.all_decorative));
    if (info.command != null) {
        info.can_expand = false;
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true, .title = true }, .eval = row.eval, .pct = 1 });
    } else if (info.cfg) |ref| {
        // its title, the switch of `enable_cfg`, and its commands
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true, .title = true }, .eval = row.eval, .pct = 1 });
        if (ref.schema != .file_path_map) try cells.append(a, .{ .flags = .{ .toggle = true }, .eval = try eval.bundles.evalWrap(c, row.eval, "$.enabled"), .em = 5.5 });
        if (ref.schema == .target) {
            try cells.append(a, .{ .button = .launch_and_run, .em = 3 });
            try cells.append(a, .{ .button = .launch_and_step_into, .em = 3 });
        }
        // RIPTIDE's (#731)
        const cfg = if (Evaluator.fromCtx(c)) |ev| snapshot.cfgOf(ev.cfgs, ref.schema, ref.index) else null;
        if (cfg) |x| if (x.elsewhere) try cells.append(a, .{ .button = .map_source_folder, .em = 3 });
        try cells.append(a, .{ .button = .remove, .em = 3 });
    } else if (info.entity) |h| {
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true, .title = true }, .eval = row.eval, .pct = 1 });
        const kind = if (Evaluator.fromCtx(c)) |ev| if (snapshot.entityOf(ev.entities, h)) |e| e.schema else null else null;
        if (kind == .process or kind == .thread) {
            try cells.append(a, .{ .flags = .{ .toggle = true }, .eval = try eval.bundles.evalWrap(c, row.eval, "$.active"), .em = 5.5 });
        }
    } else if (info.view != null) {
        // the view's escape hatch: one cell, all its rows high
        info.can_expand = false;
        try cells.append(a, .{ .kind = .view_ui, .eval = row.eval, .pct = 1 });
    } else if (query_row or new_watch_row) {
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true }, .eval = row.eval, .pct = 1 });
    } else if (info.frame != null) {
        // the selected frame's mark, the frame's function and address, its module
        info.style = "call_stack_frame";
        info.can_expand = false;
        try cells.append(a, .{ .kind = .call_stack_frame, .eval = row.eval, .pct = 0.05 });
        try cells.append(a, .{ .eval = try eval.bundles.evalWrap(c, row.eval, "$.address"), .pct = 0.75 });
        try cells.append(a, .{ .eval = try eval.bundles.evalWrap(c, row.eval, "$.module"), .pct = 0.20 });
    } else if (is_set and std.mem.eql(u8, block_type.name, "procedures")) {
        // a procedure's name, and its address
        info.style = "procedure_expr_eval";
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true }, .eval = row.eval, .pct = 0.75 });
        try cells.append(a, .{ .eval = try eval.bundles.evalWrap(c, row.eval, "lens:hex((uint64)$)"), .pct = 0.25 });
    } else if (isMeta(space.kind) and value_type.kind == .bool) {
        // a boolean member: its name, and a switch
        info.style = "normal";
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true }, .eval = row.eval, .pct = 0.35 });
        try cells.append(a, .{ .flags = .{ .toggle = true }, .eval = row.eval, .pct = 0.65 });
    } else {
        // the debugger's own text does not expand into characters; a
        // settings entry's is edited in place
        const own_text = isMeta(space.kind) and value_type.kind == .array;
        if (own_text) info.can_expand = false;
        // a debug adapter's value expands where it has children
        if (dap_sets.entryOf(c, row.eval)) |entry| info.can_expand = entry.ref != 0;
        info.style = "normal";
        try cells.append(a, .{ .flags = .{ .expr = true, .no_eval = true, .indented = true }, .eval = row.eval, .pct = 0.35 });
        // a value in memory or a register is edited as the reference's
        // editable types are; of the debugger's own, a settings entry's text
        // and a module's debug info,
        // and a debug adapter's value where it sets it
        const can_edit = if (dap_sets.entryOf(c, row.eval)) |entry|
            dap_sets.canSet(c, entry)
        else if (isMeta(space.kind))
            own_text and (space.kind == Evaluator.space_kind.meta_cfg or isDebugInfoPath(space))
        else
            row.eval.irtree.mode == .offset and !row.eval.inferred and try eval.viz.type_info.typeKeyIsEditable(c, row.eval.irtree.type_key);
        try cells.append(a, .{ .flags = .{ .can_edit = can_edit }, .eval = row.eval, .pct = 0.65 });
    }
    for (cells.items) |*cell| {
        cell.default_pct = cell.pct;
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
    /// Drawn faint: a settings entry that is disabled, or a note.
    weak: bool = false,
    /// Before `value`: a title's icons.
    icons: []const titles.Icon = &.{},
    /// After `value`: a module's debug info state.
    after: ?titles.After = null,
};

/// The title of an entity's or settings entry's own row.
fn title(c: *eval.Ctx, a: Allocator, e: core.Eval) Error!Text {
    const ev = Evaluator.fromCtx(c) orelse return .{};
    if (e.space.kind == Evaluator.space_kind.meta_ctrl_entity) {
        const x = snapshot.entityOf(ev.entities, snapshot.handleOfSpace(e.space)) orelse return .{};
        return .{ .value = try titles.entityPlain(a, ev, x), .icons = try titles.entityIcons(a, ev, x), .after = titles.entityAfter(x) };
    }
    if (try cmd_sets.of(c, e)) |k| {
        const table = target_commands.specs ++ breakpoint_commands.specs ++ path_map_commands.specs;
        const spec = ui.commands.Spec.fromName(&table, @tagName(k)) orelse return .{};
        return .{ .value = spec.display_name, .icons = if (spec.icon) |i| try a.dupe(titles.Icon, &.{.{ .kind = i }}) else &.{} };
    }
    const ref = snapshot.cfgOfSpace(e.space) orelse return .{};
    const cfg = snapshot.cfgOf(ev.cfgs, ref.schema, ref.index) orelse return .{};
    return .{ .value = try titles.cfgPlain(a, cfg), .weak = titles.disabled(cfg), .icons = try titles.cfgIcons(a, cfg, ev.input.stop_breakpoint) };
}

/// A switch's state: the boolean's value.
pub fn toggled(c: *eval.Ctx, cell: *const Cell) Error!bool {
    return (try eval.bundles.valueEvalFromEval(c, cell.eval)).value.int != 0;
}

/// The most bytes of a value string.
pub const value_cap = 1024;

/// `rd_info_from_watch_row_cell`, in `a`.
pub fn cellText(c: *eval.Ctx, a: Allocator, row: *const viz.Row, cell: *const Cell, params: *const viz.StringParams) Error!Text {
    var out: Text = .{};
    if (cell.kind != .eval) return out;
    if (cell.button) |b| return .{ .icons = try a.dupe(titles.Icon, &.{.{ .kind = switch (b) {
        .launch_and_run => .play,
        .launch_and_step_into => .play_step_forward,
        .map_source_folder => .file_outline,
        .remove => .trash,
    } }}) };
    const e = cell.eval;
    if (cell.flags.title) return title(c, a, e);
    if (e.note.len != 0) return .{ .value = if (cell.flags.no_eval) "..." else e.note, .weak = true };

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

    // a debug adapter's value: its name, and why it has none where it failed
    if (dap_sets.entryOf(c, e)) |entry| {
        if (cell.flags.no_eval) return .{ .value = entry.name };
        if (entry.failed) {
            out.value = entry.value;
            out.is_error = true;
            return out;
        }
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
        if (k == Evaluator.space_kind.meta_query or k == Evaluator.space_kind.meta_call_stack or isMeta(k)) p.flags |= viz.StringFlag.disable_string_quotes | viz.StringFlag.disable_addresses;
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
