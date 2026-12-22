//! Expression trees: building, copying, and writing them back as text.
//! Ported from the RAD Debugger's `eval/eval_parse.c` ("Expression Tree
//! Building Functions", "Expression Tree -> String Conversions") at
//! d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("core.zig");
const strings = @import("strings.zig");
const type_string = @import("types/string.zig");
const Ctx = @import("Ctx.zig");

const Allocator = std.mem.Allocator;
const Expr = core.Expr;
const ExprKind = core.ExprKind;
const nil = core.expr_nil;

/// `e_push_expr`.
pub fn push(a: Allocator, kind: ExprKind, range: core.Range) Allocator.Error!*Expr {
    const e = try a.create(Expr);
    e.* = .{ .first = nil, .last = nil, .next = nil, .prev = nil, .ref = nil, .range = range, .kind = kind };
    return e;
}

/// `e_expr_insert_child`: `child` after `prev` (first where `prev` is nil).
pub fn insertChild(parent: *Expr, prev: *Expr, child: *Expr) void {
    if (prev == nil) {
        child.next = parent.first;
        child.prev = nil;
        if (parent.first != nil) parent.first.prev = child else parent.last = child;
        parent.first = child;
    } else {
        child.next = prev.next;
        child.prev = prev;
        if (prev.next != nil) prev.next.prev = child else parent.last = child;
        prev.next = child;
    }
}

/// `e_expr_push_child`.
pub fn pushChild(parent: *Expr, child: *Expr) void {
    insertChild(parent, parent.last, child);
}

/// `e_expr_remove_child`.
pub fn removeChild(parent: *Expr, child: *Expr) void {
    if (child.prev != nil) child.prev.next = child.next else parent.first = child.next;
    if (child.next != nil) child.next.prev = child.prev else parent.last = child.prev;
    child.next = nil;
    child.prev = nil;
}

/// `e_expr_ref`.
pub fn ref(a: Allocator, target: *Expr) Allocator.Error!*Expr {
    const e = try push(a, .ref, target.range);
    e.ref = target;
    return e;
}

/// `e_expr_copy`: a deep copy of `src`, its later siblings and its
/// references.
pub fn copy(a: Allocator, src: *Expr) Allocator.Error!*Expr {
    if (src == nil) return nil;
    const Task = struct { dst_parent: *Expr, src: *Expr, is_ref: bool = false, is_sib: bool = false };
    var tasks: std.ArrayList(Task) = .empty;
    defer tasks.deinit(a);
    try tasks.append(a, .{ .dst_parent = nil, .src = src });
    var result = nil;
    var i: usize = 0;
    while (i < tasks.items.len) : (i += 1) {
        const t = tasks.items[i];
        const dst = try push(a, t.src.kind, t.src.range);
        dst.mode = t.src.mode;
        dst.space = t.src.space;
        dst.type_key = t.src.type_key;
        dst.value = t.src.value;
        dst.string = try a.dupe(u8, t.src.string);
        dst.bytecode = try a.dupe(u8, t.src.bytecode);
        dst.disambiguator = try a.dupe(u8, t.src.disambiguator);
        dst.qualifier = try a.dupe(u8, t.src.qualifier);
        if (t.dst_parent == nil) {
            result = dst;
        } else if (t.is_ref) {
            t.dst_parent.ref = dst;
        } else if (t.is_sib) {
            t.dst_parent.next = dst;
            dst.prev = t.dst_parent;
        } else {
            pushChild(t.dst_parent, dst);
        }
        if (t.src.next != nil) try tasks.append(a, .{ .dst_parent = dst, .src = t.src.next, .is_sib = true });
        if (t.src.ref != nil) try tasks.append(a, .{ .dst_parent = dst, .src = t.src.ref, .is_ref = true });
        var child = t.src.first;
        while (child != nil) : (child = child.next) try tasks.append(a, .{ .dst_parent = dst, .src = child });
    }
    return result;
}

/// `e_append_strings_from_expr`: `expr` written as text, `$` standing for
/// `parent` where `parent` is not empty.
pub fn write(c: *Ctx, a: Allocator, w: *std.Io.Writer, expr: *Expr, parent: []const u8) error{ OutOfMemory, WriteFailed }!void {
    switch (expr.kind) {
        .leaf_bytecode, .leaf_identifier => {
            if (expr.qualifier.len != 0) try w.print("{s}:", .{expr.qualifier});
            if (std.mem.eql(u8, expr.string, "$") and parent.len != 0) try w.writeAll(parent) else try w.writeAll(expr.string);
            if (expr.disambiguator.len != 0) try w.print("#{s}", .{expr.disambiguator});
        },
        .leaf_string_literal => try w.print("\"{s}\"", .{expr.string}),
        .leaf_u64 => try w.print("{d}", .{expr.value.int}),
        .leaf_offset => try w.print("0x{x}", .{expr.value.int}),
        .leaf_file_path => try w.print("file:\"{s}\"", .{try strings.escapedFromRaw(a, expr.string)}),
        .leaf_f64 => try w.print("{d:.6}", .{expr.value.float64}),
        .leaf_f32 => try w.print("{d:.6}", .{expr.value.float32}),
        .type_ident => try w.writeAll(try type_string.fromKey(c, a, expr.type_key)),
        .ref => try write(c, a, w, expr.ref, parent),
        else => {
            const info = expr.kind.opInfo();
            const seps = [_][]const u8{ info.pre, info.sep, info.post };
            var sep_idx: usize = 0;
            var child = expr.first;
            while (true) : (child = child.next) {
                if (sep_idx == seps.len - 1 and child != nil) {
                    try w.writeAll(info.chain);
                } else {
                    try w.writeAll(seps[sep_idx]);
                    sep_idx += 1;
                }
                if (child == nil) break;
                const need_parens = child.kind.opInfo().precedence > info.precedence;
                if (need_parens) try w.writeByte('(');
                try write(c, a, w, child, parent);
                if (need_parens) try w.writeByte(')');
            }
        },
    }
}

/// `e_string_from_expr`.
pub fn toString(c: *Ctx, a: Allocator, expr: *Expr, parent: []const u8) Allocator.Error![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    write(c, a, &out.writer, expr, parent) catch return error.OutOfMemory;
    return out.written();
}
