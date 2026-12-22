//! The leaves and type expressions: bytecode, string literals, numbers,
//! offsets and values, type names, `unsigned`, pointer and array types,
//! and definitions. Ported from the RAD Debugger's `eval/eval_ir.c`
//! (their cases of `e_push_irtree_and_type_from_expr`) at d33d0a49 (MIT;
//! Epic Games Tools). File paths are not ported: the reference reads the
//! file system for them, and this evaluator has no file or folder types.
// cspell:ignore irtree

const std = @import("std");
const core = @import("../core.zig");
const build = @import("build.zig");
const gen = @import("gen.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const ops = @import("../types/ops.zig");

const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const TypeKind = core.TypeKind;
const Error = core.Error;

/// The cases not handled elsewhere.
pub fn leaf(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    switch (expr.kind) {
        .leaf_bytecode => {
            const n = try build.bytecodeNoCopy(g.a, expr.bytecode);
            n.space = expr.space;
            result.root = n;
            result.type_key = expr.type_key;
            result.mode = expr.mode;
        },
        .leaf_string_literal => {
            result.root = try build.stringLiteral(g.a, expr.string);
            result.type_key = try keys.consArray(c, keys.basic(.uchar8), expr.string.len, 0);
            result.mode = .value;
        },
        .leaf_u64 => {
            const v = expr.value.int;
            result.root = try build.constU(g.a, v);
            result.type_key = keys.basic(if (v <= std.math.maxInt(i32)) .s32 else if (v <= std.math.maxInt(i64)) .s64 else .u64);
            result.mode = .value;
        },
        .leaf_f64 => {
            result.root = try build.constU(g.a, expr.value.int);
            result.type_key = keys.basic(.f64);
            result.mode = .value;
        },
        .leaf_f32 => {
            result.root = try build.constU(g.a, std.mem.readInt(u32, expr.value.bytes[0..4], .little));
            result.type_key = keys.basic(.f32);
            result.mode = .value;
        },
        .leaf_offset => {
            const n = try build.node(g.a, .const_u64);
            n.value = expr.value;
            n.space = expr.space;
            result.root = n;
            result.type_key = expr.type_key;
            result.mode = .offset;
        },
        .leaf_value => {
            const n = try build.node(g.a, .const_u128);
            n.value = expr.value;
            n.space = expr.space;
            result.root = n;
            result.type_key = expr.type_key;
            result.mode = .value;
        },
        .type_ident => {
            result.root = try build.constU(g.a, 0);
            result.root.space = expr.space;
            result.type_key = expr.type_key;
            result.mode = .null;
        },
        .unsigned => {
            result.* = try g.subDefault(expr.first);
            const kind = keys.kindFromKey(try ops.unwrap(c, result.type_key, ops.Unwrap.all_decorative));
            if (kinds.isSigned(kind)) {
                result.type_key = keys.basic(unsignedKind(kind));
            } else {
                try g.msg(result, expr.first.range, "Cannot apply an `unsigned` modifier to this type.");
            }
        },
        .ptr => {
            result.* = try g.subDefault(expr.first);
            result.type_key = try keys.consPtr(c, c.base.primary_module.arch, result.type_key, 1, 0);
        },
        .array => {
            result.* = try g.subDefault(expr.first);
            result.type_key = try keys.consArray(c, result.type_key, expr.value.int, 0);
        },
        .func => try g.msg(result, expr.range, "Function type expressions are currently not supported."),
        .define => {
            const lhs = expr.first;
            result.* = try g.subDefault(lhs.next);
            if (lhs.kind != .leaf_identifier) try g.msg(result, expr.range, "Left side of assignment must be an unused identifier.");
        },
        else => {},
    }
}

fn unsignedKind(k: TypeKind) TypeKind {
    return switch (k) {
        .char8 => .uchar8,
        .char16 => .uchar16,
        .char32 => .uchar32,
        .s8 => .u8,
        .s16 => .u16,
        .s32 => .u32,
        .s64 => .u64,
        .s128 => .u128,
        .s256 => .u256,
        .s512 => .u512,
        else => k,
    };
}
