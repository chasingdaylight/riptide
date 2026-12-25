//! The `call_stack` collection (`query:call_stack`): a set whose elements
//! are the stopped thread's frames, and a thread's member of that name
//! (`query:threads[i].call_stack`), whose elements are its own, `[i]` a `call_stack_frame` whose
//! `.address` is the frame's instruction as a pointer to a function, as
//! deep as the frame's inlining, and whose `.module` is its module's name.
//! Ported from the RAD Debugger's `src/raddbg/raddbg_eval.c` (the
//! `call_stack` and `call_stack_frame` type hooks), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Here
//! `.module` stands in for the reference's module entity.

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const Evaluator = @import("Evaluator.zig");
const snapshot = @import("snapshot.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const build = eval.ir.build;
const keys = eval.types.keys;
const Error = core.Error;
const IrTreeAndType = core.IrTreeAndType;

/// `call_stack` as a macro of `macro_map`.
pub fn insert(c: *eval.Ctx, a: Allocator, macro_map: *eval.maps.ExprMap) Error!void {
    const e = try eval.expr.push(a, .leaf_offset, .{});
    e.type_key = try setType(c);
    e.space = .make(Evaluator.space_kind.meta_query);
    try macro_map.insert(a, "call_stack", e);
}

/// The set type of a call stack.
pub fn setType(c: *eval.Ctx) Error!core.TypeKey {
    return keys.cons(c, .{ .kind = .set, .name = "call_stack", .access = &callStackAccess, .expand = .{ .info = &callStackInfo } });
}

/// The thread whose call stack, or frame of it, is in `space`; null for
/// the selected thread's.
fn threadOf(c: *const eval.Ctx, space: core.Space) ?*const snapshot.Entity {
    if (space.kind != Evaluator.space_kind.meta_ctrl_entity and space.kind != Evaluator.space_kind.meta_call_stack) return null;
    const ev = Evaluator.fromCtx(c) orelse return null;
    return snapshot.entityOf(ev.entities, snapshot.handleOfSpace(space));
}

fn framesOf(c: *const eval.Ctx, space: core.Space) Error![]const Evaluator.Frame {
    const ev = Evaluator.fromCtx(c) orelse return &.{};
    const t = threadOf(c, space) orelse return ev.call_stack;
    return ev.stackOf(t.handle, t.process);
}

/// `E_TYPE_EXPAND_INFO_FUNCTION_DEF(call_stack)`.
fn callStackInfo(c: *eval.Ctx, a: Allocator, e: core.Eval, filter: []const u8) Error!core.TypeExpandInfo {
    _ = .{ a, filter };
    return .{ .expr_count = (try framesOf(c, e.space)).len };
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(call_stack)`: `[i]` is frame `i`.
fn callStackAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = overridden;
    var result: IrTreeAndType = .{};
    if (expr.kind != .array_index) return result;
    const i = (try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromExpr(c, expr.first.next))).value.int;
    const space = try snapshot.spaceOfTree(c, lhs.root);
    if (i >= (try framesOf(c, space)).len) return result;
    var own: core.Space = .make(Evaluator.space_kind.meta_call_stack);
    if (threadOf(c, space)) |t| own = snapshot.entitySpace(Evaluator.space_kind.meta_call_stack, t.handle, 0);
    result.root = try build.setSpace(a, own, try build.constU(a, i));
    result.type_key = try keys.cons(c, .{ .kind = .set, .name = "call_stack_frame", .access = &frameAccess });
    result.mode = .value;
    return result;
}

/// A frame, and the thread it is of where that is named.
const Found = struct { frame: Evaluator.Frame, thread: ?*const snapshot.Entity };

/// The frame a `call_stack_frame`'s tree is, as the reference's irext
/// finds it.
fn frameOf(c: *eval.Ctx, tree: *const IrTreeAndType) Error!?Found {
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const ops = try eval.ir.lower.fromIrtree(c, scratch.allocator(), tree.root);
    const bytecode = try eval.ir.lower.bytecodeFromOplist(scratch.allocator(), &ops);
    const got = try eval.interpret.interpret(c, bytecode);
    const all = try framesOf(c, got.space);
    if (got.value.int >= all.len) return null;
    return .{ .frame = all[@intCast(got.value.int)], .thread = threadOf(c, got.space) };
}

/// `E_TYPE_ACCESS_FUNCTION_DEF(call_stack_frame)`: `.address` and
/// `.module`. A debug adapter's frame's `.address` is its name.
fn frameAccess(c: *eval.Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *core.Expr, lhs: *const IrTreeAndType) Error!IrTreeAndType {
    _ = overridden;
    var result: IrTreeAndType = .{};
    if (expr.kind != .member_access) return result;
    const found = try frameOf(c, lhs) orelse return result;
    const f = found.frame;
    const name = expr.first.next.string;
    // a debug adapter's frame is named by it, not found at its address
    const by_adapter = if (Evaluator.fromCtx(c)) |ev| ev.input.dap != null else false;
    if (by_adapter and std.mem.eql(u8, name, "address")) {
        const text = if (f.procedure.len != 0) f.procedure else try a.print("0x{x}", .{f.ip});
        result.root = try build.setSpace(a, .make(Evaluator.space_kind.meta_call_stack), try build.stringLiteral(a, text));
        result.type_key = try keys.consArray(c, keys.basic(.uchar8), text.len, 0);
        result.mode = .value;
    } else if (std.mem.eql(u8, name, "address")) {
        const space = if (found.thread) |t| Evaluator.spaceOf(Evaluator.space_kind.memory, t.process) else c.base.thread_process_space;
        result.root = try build.setSpace(a, space, try build.constU(a, f.ip));
        result.type_key = try keys.cons(c, .{ .arch = c.base.thread_arch, .kind = .ptr, .direct_key = keys.basic(.function), .count = 1, .depth = f.inline_depth });
        result.mode = .value;
    } else if (std.mem.eql(u8, name, "module")) {
        result.root = try build.setSpace(a, .make(Evaluator.space_kind.meta_call_stack), try build.stringLiteral(a, f.module));
        result.type_key = try keys.consArray(c, keys.basic(.uchar8), f.module.len, 0);
        result.mode = .value;
    }
    return result;
}
