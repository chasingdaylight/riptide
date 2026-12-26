//! The value string of an evaluation, made piece by piece by a stack of
//! tasks: one per value, each giving a piece per step and pushing tasks
//! for the values inside it. Ported from the RAD Debugger's
//! `eval_visualization/eval_visualization_core.c` ("tree stringification
//! iterator", "eval -> string path") at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("../types/keys.zig");
const ops = @import("../types/ops.zig");
const cache = @import("../types/cache.zig");
const expand = @import("../types/expand.zig");
const type_string = @import("../types/string.zig");
const bundles = @import("../bundles.zig");
const strings = @import("../strings.zig");
const viz = @import("core.zig");
const leaf = @import("leaf.zig");
const string_ptr = @import("string_ptr.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const Eval = core.Eval;
const StringParams = viz.StringParams;
const StringFlag = viz.StringFlag;

/// `EV_StringIterTask`.
pub const Task = struct {
    next: ?*Task = null,
    params: StringParams = .{},
    eval: Eval = .nil,
    idx: u64 = 0,
    depth: i32 = 0,
    redirect_to_sets_and_structs: bool = false,
    user_data: ?*anyopaque = null,
};

/// `EV_StringIter`.
pub const Iter = struct {
    top_task: ?*Task = null,
    free_task: ?*Task = null,
};

/// What one step of the top task gives: a piece, whether the task is
/// done, and a task to push.
pub const Step = struct {
    out: []const u8 = "",
    need_pop: bool = true,
    new_task: ?Task = null,
};

/// `ev_string_iter_begin`.
pub fn begin(a: Allocator, eval: Eval, params: *const StringParams) Allocator.Error!*Iter {
    const it = try a.create(Iter);
    const task = try a.create(Task);
    task.* = .{ .eval = eval, .params = params.* };
    it.* = .{ .top_task = task };
    return it;
}

/// `ev_string_iter_next`: the next piece into `out`; false when done.
pub fn next(c: *Ctx, a: Allocator, it: *Iter, out: *[]const u8) Error!bool {
    out.* = "";
    const top = it.top_task orelse return false;
    var step: Step = .{};
    try stepTask(c, a, top, &step);
    out.* = step.out;
    top.idx += 1;
    if (step.need_pop) {
        it.top_task = top.next;
        top.next = it.free_task;
        it.free_task = top;
    }
    if (step.new_task) |nt| {
        const t = if (it.free_task) |f| blk: {
            it.free_task = f.next;
            break :blk f;
        } else try a.create(Task);
        t.* = nt;
        t.depth = top.depth + @intFromBool(!step.need_pop);
        t.idx = 0;
        t.next = it.top_task;
        it.top_task = t;
    }
    return true;
}

/// A task for `eval` with `params`.
fn taskOf(params: StringParams, eval: Eval) Task {
    return .{ .params = params, .eval = eval };
}

/// The same value as its type's direct type.
fn directEval(c: *Ctx, eval: Eval) Error!Eval {
    var e = eval;
    e.irtree.type_key = try ops.direct(c, eval.irtree.type_key);
    return e;
}

/// One step of `task`.
fn stepTask(c: *Ctx, a: Allocator, task: *Task, step: *Step) Error!void {
    const params = &task.params;
    const eval = task.eval;
    const type_key = eval.irtree.type_key;
    const kind = keys.kindFromKey(type_key);

    // a type is shown as its name
    if (eval.irtree.mode == .null and !type_key.isZero()) {
        step.out = try type_string.fromKey(c, a, type_key);
        return;
    }
    // a part of a record that is in no place; not the reference's
    if (eval.code == .unknown_value) {
        step.out = "?";
        return;
    }
    switch (kind) {
        .@"enum" => try enumStep(c, a, task, step),
        .lens => {
            if (task.redirect_to_sets_and_structs) {
                const t = try cache.typeFromKey(c, type_key);
                const brackets = t.flags & core.TypeFlag.array_like_expansion != 0;
                return expansionStep(c, a, task, step, if (brackets) "[" else "{", if (brackets) "]" else "}");
            }
            try lensStep(c, task, step);
        },
        .meta_expr => {
            const t = try cache.typeFromKey(c, type_key);
            if (params.flags & StringFlag.read_only_display_rules == 0) {
                step.out = t.name;
                return;
            }
            switch (task.idx) {
                0 => {
                    step.out = try std.fmt.allocPrint(a, "{s} (", .{t.name});
                    step.need_pop = false;
                    step.new_task = taskOf(params.*, try directEval(c, eval));
                },
                1 => step.out = ")",
                else => {},
            }
        },
        .alias, .modifier, .meta_description, .meta_display_name => {
            step.new_task = taskOf(params.*, try directEval(c, eval));
        },
        .bitfield => {
            step.new_task = taskOf(params.*, try directEval(c, try bundles.valueEvalFromEval(c, eval)));
        },
        .function, .ptr, .lref, .rref, .array => switch (try string_ptr.step(c, a, task, kind, step)) {
            .done => {},
            .brackets => try expansionStep(c, a, task, step, "[", "]"),
        },
        .@"struct", .@"union", .class, .incomplete_struct, .incomplete_union, .incomplete_class, .set => {
            try expansionStep(c, a, task, step, "{", "}");
        },
        else => {
            const value_eval = try bundles.valueEvalFromEval(c, eval);
            step.out = try leaf.simpleTypedEval(c, a, params, value_eval);
        },
    }
}

/// An enum: `Type.name`, followed by ` (value)` with read-only display
/// rules; the value alone where no name matches.
fn enumStep(c: *Ctx, a: Allocator, task: *Task, step: *Step) Error!void {
    const params = &task.params;
    const eval = task.eval;
    switch (task.idx) {
        0 => {
            const t = try cache.typeFromKey(c, eval.irtree.type_key);
            const value_eval = try bundles.valueEvalFromEval(c, eval);
            var constant_name: []const u8 = "";
            const vals = t.enum_vals orelse &.{};
            for (vals[0..@min(vals.len, @as(usize, @intCast(t.count)))]) |v| {
                if (value_eval.value.int == v.val) {
                    constant_name = v.name;
                    break;
                }
            }
            var suffix = constant_name;
            if (strings.matchSloppy(suffix, t.name)) {
                suffix = suffix[@min(t.name.len, suffix.len)..];
                if (strings.matchSloppy(suffix, "_")) suffix = suffix[@min(1, suffix.len)..];
            }
            if (suffix.len != 0) {
                step.out = try std.fmt.allocPrint(a, "{s}.{s}", .{ t.name, suffix });
                if (params.flags & StringFlag.read_only_display_rules != 0) step.need_pop = false;
            } else {
                step.new_task = taskOf(params.*, try directEval(c, value_eval));
            }
        },
        1 => {
            step.out = " (";
            step.need_pop = false;
            step.new_task = taskOf(params.*, try directEval(c, try bundles.valueEvalFromEval(c, eval)));
        },
        2 => step.out = ")",
        else => {},
    }
}

/// The value of `expr` under `parent`.
fn valueFromExpr(c: *Ctx, parent: core.Key, expr: *core.Expr) Error!core.Value {
    _ = try bundles.parentKeyPush(c, parent);
    defer _ = bundles.parentKeyPop(c);
    return (try bundles.valueEvalFromEval(c, try bundles.evalFromExpr(c, expr))).value;
}

/// A lens: those that change how numbers and strings are written set
/// the parameters for the value; a lens that expands its own way is
/// written as its expansion; any other is passed through.
fn lensStep(c: *Ctx, task: *Task, step: *Step) Error!void {
    const params = &task.params;
    const eval = task.eval;
    const t = try cache.typeFromKey(c, eval.irtree.type_key);
    const element_kind = keys.kindFromKey(try ops.unwrap(c, t.direct_type_key, ops.Unwrap.all));
    const args = t.args orelse &.{};
    const has_arg = t.count >= 1 and args.len >= 1;
    var lens_params = params.*;
    var applied = true;
    const name = t.name;
    if (std.mem.eql(u8, name, "bin")) {
        lens_params.radix = 2;
    } else if (std.mem.eql(u8, name, "oct")) {
        lens_params.radix = 8;
    } else if (std.mem.eql(u8, name, "dec")) {
        lens_params.radix = 10;
    } else if (std.mem.eql(u8, name, "hex")) {
        lens_params.radix = 16;
    } else if (std.mem.eql(u8, name, "digits") and has_arg) {
        lens_params.min_digits = @truncate((try valueFromExpr(c, eval.key, args[0])).int);
    } else if (std.mem.eql(u8, name, "no_string")) {
        lens_params.flags |= StringFlag.disable_strings;
    } else if (std.mem.eql(u8, name, "no_char")) {
        lens_params.flags |= StringFlag.disable_chars;
    } else if (std.mem.eql(u8, name, "no_addr")) {
        lens_params.flags |= StringFlag.disable_addresses;
    } else if (std.mem.eql(u8, name, "array") and has_arg and (element_kind.within(.char8, .uchar32) or element_kind == .s8 or element_kind == .u8)) {
        lens_params.limit_strings = true;
        lens_params.limit_strings_size = (try valueFromExpr(c, eval.key, args[0])).int;
    } else {
        applied = false;
    }
    if (applied) {
        step.new_task = taskOf(lens_params, try directEval(c, eval));
    } else if (t.kind != .lens or t.expand.info != null) {
        var nt = taskOf(params.*, eval);
        nt.redirect_to_sets_and_structs = true;
        step.new_task = nt;
    } else {
        step.new_task = taskOf(lens_params, try directEval(c, eval));
    }
}

/// `EV_ExpandedTypeData`: the expansion a struct, set or array is
/// written as.
const ExpandedTypeData = struct {
    type: *const core.Type,
    rule: expand.Rule = expand.default_rule,
    info: core.TypeExpandInfo = .{},
};

/// Structs, sets and arrays (and lenses that expand): the opener, each
/// element of the expansion after `, `, and the closer.
fn expansionStep(c: *Ctx, a: Allocator, task: *Task, step: *Step, opener: []const u8, closer: []const u8) Error!void {
    const params = &task.params;
    const eval = task.eval;
    const data: *ExpandedTypeData = if (task.user_data) |p| @ptrCast(@alignCast(p)) else blk: {
        const d = try a.create(ExpandedTypeData);
        d.* = .{ .type = try cache.typeFromKey(c, eval.irtree.type_key) };
        task.user_data = d;
        break :blk d;
    };
    if (task.idx == 0) {
        if (data.type.flags & core.TypeFlag.stub_single_line_expansion != 0) {
            step.out = try std.fmt.allocPrint(a, "{s}...{s}", .{ opener, closer });
        } else {
            step.need_pop = false;
            data.rule = try expand.ruleFromTypeKey(c, eval.irtree.type_key);
            data.info = try data.rule.info(c, a, eval, params.filter);
            step.out = opener;
        }
        return;
    }
    if (task.idx == data.info.expr_count + 1) {
        step.out = closer;
        return;
    }
    step.need_pop = false;
    var next_eval: [1]Eval = .{.nil};
    try data.rule.range(c, a, data.info.user_data, eval, params.filter, .{ .min = task.idx - 1, .max = task.idx }, &next_eval);
    if (next_eval[0].note.len != 0) {
        step.out = if (task.idx > 1) ", ..." else "...";
    } else if (!next_eval[0].expr.isNil()) {
        step.new_task = taskOf(params.*, next_eval[0]);
        if (task.idx > 1) step.out = ", ";
    }
}

/// `ev_value_string_from_eval`: the pieces joined, cut to `cap` bytes
/// with `...` where they run past it. One that was inferred is in
/// `?!? 14 ?!?` (emanspeaks, 2026-12-24; #632).
pub fn valueStringFromEval(c: *Ctx, a: Allocator, params: *const StringParams, eval: Eval, cap: u64) Error![]const u8 {
    var scratch_state: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();
    var out: std.ArrayList(u8) = .empty;
    const it = try begin(scratch, eval, params);
    var piece: []const u8 = "";
    while (try next(c, scratch, it, &piece)) {
        if (out.items.len + piece.len > cap) {
            const chop = (out.items.len + piece.len - cap) + 3;
            try out.appendSlice(a, piece[0 .. piece.len - @min(piece.len, chop)]);
            try out.appendSlice(a, "...");
            break;
        }
        try out.appendSlice(a, piece);
    }
    if (eval.inferred and out.items.len != 0) return a.print("?!? {s} ?!?", .{out.items});
    return out.toOwnedSlice(a);
}
