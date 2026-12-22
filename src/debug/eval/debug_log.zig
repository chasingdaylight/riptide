//! A text report of one expression's evaluation: its tokens, its tree,
//! the chain of its type, and its IR tree. Ported from the RAD Debugger's
//! `eval/eval_core.c` (`e_debug_log_from_expr_string`) at d33d0a49 (MIT;
//! Epic Games Tools). Ops are named by their Zig tags (`mem_read`), not
//! the reference's (`MemRead`).
// cspell:ignore irtree irnode

const std = @import("std");
const core = @import("core.zig");
const parse = @import("parse.zig");
const cache = @import("types/cache.zig");
const ops = @import("types/ops.zig");
const gen = @import("ir/gen.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const Writer = std.Io.Writer;

fn indent(w: *Writer, depth: usize) Writer.Error!void {
    try w.splatByteAll(' ', depth * 4);
}

fn writeExpr(w: *Writer, e: *const core.Expr, depth: usize) Writer.Error!void {
    try indent(w, depth);
    try w.writeAll(e.kind.name());
    switch (e.kind) {
        .leaf_u64 => try w.print(" ({d})", .{e.value.int}),
        .leaf_identifier => try w.print(" (`{s}`)", .{e.string}),
        else => {},
    }
    try w.writeAll("\n");
    var child = e.first;
    while (!child.isNil()) : (child = child.next) try writeExpr(w, child, depth + 1);
}

fn writeIrNode(w: *Writer, n: *const core.IrNode, depth: usize) Writer.Error!void {
    try indent(w, depth);
    if (@backingInt(n.op) < core.EvalOp.count) try w.writeAll(@tagName(n.op));
    if (n.value.int != 0) try w.print(" ({d})", .{n.value.int});
    try w.writeAll("\n");
    var child = n.first;
    while (!child.isNil()) : (child = child.next) try writeIrNode(w, child, depth + 1);
}

/// `e_debug_log_from_expr_string`.
pub fn fromExprString(c: *Ctx, a: Allocator, string: []const u8) (core.Error || Writer.Error)![]u8 {
    var out: Writer.Allocating = .init(a);
    errdefer out.deinit();
    const w = &out.writer;
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const sa = scratch.allocator();

    try w.print("`{s}`\n", .{string});
    const p = try parse.fromString(c, sa, string);
    try w.writeAll("    tokens:\n");
    for (p.tokens) |t| {
        try w.print("        {s}: `{s}`\n", .{ t.kind.name(), string[@intCast(t.range.min)..@intCast(t.range.max)] });
    }
    try w.writeAll("    expr:\n");
    try writeExpr(w, p.expr, 2);

    const irtree = try gen.irtreeAndTypeFromExpr(c, sa, null, gen.default_rule, false, false, p.expr);
    try w.writeAll("    type:\n");
    var depth: usize = 2;
    var key = irtree.type_key;
    while (!key.isZero()) : (depth += 1) {
        const t = try cache.typeFromKey(c, key);
        try indent(w, depth);
        try w.print("{s}\n", .{t.kind.basicString()});
        key = try ops.direct(c, key);
    }

    try w.writeAll("    ir_tree:\n");
    try writeIrNode(w, irtree.root, 2);
    try w.writeAll("\n");
    return out.toOwnedSlice();
}
