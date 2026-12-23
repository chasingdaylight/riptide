//! The `call_stack` collection (`query:call_stack`): a set whose elements
//! are the stopped thread's frames, `[i]` a `call_stack_frame` whose
//! `.address` is the frame's instruction as a pointer to a function, as
//! deep as the frame's inlining, and whose `.module` is its module's name.
//! Ported from the RAD Debugger's `src/raddbg/raddbg_eval.c` (the
//! `call_stack` and `call_stack_frame` type hooks), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference's frames are any thread's, in its space; here they are the
//! stopped thread's, which the evaluator holds, and `.module` stands in
//! for the reference's module entity.

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const Evaluator = @import("Evaluator.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const build = eval.ir.build;
const keys = eval.types.keys;
const Error = core.Error;
const IrTreeAndType = core.IrTreeAndType;

/// `call_stack` as a macro of `macro_map`.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    const e = try eval.expr.push(a, .leaf_offset, .{});
    e.type_key = try keys.cons(c, .{ .kind = .set, .name = "call_stack", .access = &callStackAccess, .expand = .{ .info = &callStackInfo } });
    e.space = .make(Evaluator.space_kind.meta_query);
    try macro_map.insert(a, "call_stack", e);
}

fn framesOf(c: *const eval.Ctx) []const Evaluator.Frame {
    const ev = Evaluator.fromCtx(c) orelse return &.{};
    return ev.call_stack;
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(call_stack)`.
fn callStackInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = .{ a, e, filter };
    return .{ .expr_count = framesOf(c).len };
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(call_stack)`: `[i]` is frame `i`.
fn callStackAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = .{ overridden, lhs };
    var result: IrTreeAndType = .{};
    if (expr.kind != .array_index) return result;
    const i = (try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromExpr(c, expr.first.next))).value.int;
    if (i >= framesOf(c).len) return result;
    result.root = try build.setSpace(a, .make(Evaluator.space_kind.meta_call_stack), try build.constU(a, i));
    result.type_key = try keys.cons(c, .{ .kind = .set, .name = "call_stack_frame", .access = &frameAccess });
    result.mode = .value;
    return result;
}

/// The frame a `call_stack_frame`'s tree is, as the reference's irext
/// finds it.
fn frameOf(c: *eval.Ctx, tree: *const IrTreeAndType) Error!?Evaluator.Frame {
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const ops = try eval.ir.lower.fromIrtree(c, scratch.allocator(), tree.root);
    const bytecode = try eval.ir.lower.bytecodeFromOplist(scratch.allocator(), &ops);
    const i = eval.interpret.interpret(c, bytecode).value.int;
    const all = framesOf(c);
    return if (i < all.len) all[@intCast(i)] else null;
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(call_stack_frame)`: `.address` and
/// `.module`. A debug adapter's frame's `.address` is its name.
fn frameAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = overridden;
    var result: IrTreeAndType = .{};
    if (expr.kind != .member_access) return result;
    const f = try frameOf(c, lhs) orelse return result;
    const name = expr.first.next.string;
    // a debug adapter's frame is named by it, not found at its address
    const by_adapter = if (Evaluator.fromCtx(c)) |ev| ev.input.dap != null else false;
    if (by_adapter and std.mem.eql(u8, name, "address")) {
        const text = if (f.procedure.len != 0) f.procedure else try a.print("0x{x}", .{f.ip});
        result.root = try build.setSpace(a, .make(Evaluator.space_kind.meta_call_stack), try build.stringLiteral(a, text));
        result.type_key = try keys.consArray(c, keys.basic(.uchar8), text.len, 0);
        result.mode = .value;
    } else if (std.mem.eql(u8, name, "address")) {
        result.root = try build.setSpace(a, c.base.thread_process_space, try build.constU(a, f.ip));
        result.type_key = try keys.cons(c, .{ .arch = c.base.thread_arch, .kind = .ptr, .direct_key = keys.basic(.function), .count = 1, .depth = f.inline_depth });
        result.mode = .value;
    } else if (std.mem.eql(u8, name, "module")) {
        result.root = try build.setSpace(a, .make(Evaluator.space_kind.meta_call_stack), try build.stringLiteral(a, f.module));
        result.type_key = try keys.consArray(c, keys.basic(.uchar8), f.module.len, 0);
        result.mode = .value;
    }
    return result;
}
