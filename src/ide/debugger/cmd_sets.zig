//! The `commands` collection (`query:commands.NAME`) as far as the tables
//! of settings entries have rows of it: a command's row runs it. Ported
//! from the RAD Debugger's `src/raddbg/raddbg_eval.c` (the `commands` type
//! hooks), and the `@collection_commands` of the `breakpoint`, `target` and
//! `file_path_map` schemas (`src/raddbg/raddbg.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const Evaluator = @import("Evaluator.zig");
const schemas = @import("schemas.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const Error = core.Error;
const IrTreeAndType = core.IrTreeAndType;

/// The commands with rows, by their names.
pub const Kind = enum { add_target, add_breakpoint, clear_breakpoints, add_file_path_map };

/// The commands before the entries of `s`.
pub fn ofSet(s: schemas.Schema) []const Kind {
    return switch (s) {
        .breakpoint => &.{ .add_breakpoint, .clear_breakpoints },
        .target => &.{.add_target},
        .file_path_map => &.{.add_file_path_map},
        .thread, .process, .module => &.{},
    };
}

pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    const e = try eval.expr.push(a, .leaf_offset, .{});
    e.type_key = try eval.types.keys.cons(c, .{ .kind = .set, .name = "commands", .access = &access });
    e.space = .make(Evaluator.space_kind.meta_query);
    try macro_map.insert(a, "commands", e);
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(commands)`: `.NAME` is the command's number.
fn access(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = .{ c, overridden, lhs };
    var result: IrTreeAndType = .{};
    if (expr.kind != .member_access) return result;
    const k = std.meta.stringToEnum(Kind, expr.first.next.string) orelse return result;
    result.root = try eval.ir.build.setSpace(a, .make(Evaluator.space_kind.meta_cmd), try eval.ir.build.constU(a, @backingInt(k)));
    result.type_key = eval.types.keys.basic(.u64);
    result.mode = .value;
    return result;
}

/// The command `e` is, if it is one.
pub fn of(c: *eval.Ctx, e: core.Eval) Error!?Kind {
    if (e.space.kind != Evaluator.space_kind.meta_cmd) return null;
    const n = (try eval.bundles.valueEvalFromEval(c, e)).value.int;
    if (n >= @typeInfo(Kind).@"enum".field_names.len) return null;
    return @fromBackingInt(@intCast(n));
}
