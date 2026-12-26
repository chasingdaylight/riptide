//! The evaluator's shared types: keys, messages, values, spaces, type keys,
//! tokens, expression trees, IR trees, interpretations and evaluations,
//! types and their members, and the hooks types carry. Ported from the
//! RAD Debugger's `eval/eval_core.h` at d33d0a49 (MIT; Epic Games Tools).
//!
//! Trees end in nil nodes (`expr_nil`, `irnode_nil`), as in the reference:
//! a node's missing child, sibling or reference is the nil node, never
//! null, and the nil nodes are never written.

const std = @import("std");
const rstd = @import("rstd");
const tables = @import("tables.zig");
const Namer = @import("../namer.zig").Namer;

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");

pub const TypeKind = tables.TypeKind;
pub const ExprKind = tables.ExprKind;
pub const TokenKind = tables.TokenKind;
pub const InterpretationCode = tables.InterpretationCode;
pub const EvalOp = rstd.rdi.eval.EvalOp;
pub const EvalTypeGroup = rstd.rdi.eval.EvalTypeGroup;
pub const Arch = rstd.arch.Arch;

/// `Rng1U64`: `[min, max)`.
pub const Range = struct {
    min: u64 = 0,
    max: u64 = 0,

    pub fn len(r: Range) u64 {
        return r.max -| r.min;
    }

    /// `union_1u64`.
    pub fn join(a: Range, b: Range) Range {
        return .{ .min = @min(a.min, b.min), .max = @max(a.max, b.max) };
    }

    /// `intersect_1u64`.
    pub fn intersect(a: Range, b: Range) Range {
        const lo = @max(a.min, b.min);
        return .{ .min = lo, .max = @max(lo, @min(a.max, b.max)) };
    }
};

/// `E_Key`: names one evaluation in the cache.
pub const Key = struct {
    u64: u64 = 0,

    pub const zero: Key = .{};

    pub fn eql(a: Key, b: Key) bool {
        return a.u64 == b.u64;
    }
};

/// `E_MsgKind`, ordered by severity.
pub const MsgKind = enum(u8) {
    null,
    malformed_input,
    missing_info,
    resolution_failure,
    interpretation_error,
};

/// `E_Msg`.
pub const Msg = struct {
    next: ?*Msg = null,
    kind: MsgKind = .null,
    range: Range = .{},
    text: []const u8 = "",
};

/// `E_MsgList`.
pub const MsgList = struct {
    first: ?*Msg = null,
    last: ?*Msg = null,
    max_kind: MsgKind = .null,
    count: u64 = 0,

    /// `e_msg`.
    pub fn push(list: *MsgList, a: Allocator, kind: MsgKind, range: Range, text: []const u8) Allocator.Error!void {
        const m = try a.create(Msg);
        m.* = .{ .kind = kind, .range = range, .text = text };
        if (list.last) |l| l.next = m else list.first = m;
        list.last = m;
        list.count += 1;
        if (@backingInt(kind) > @backingInt(list.max_kind)) list.max_kind = kind;
    }

    /// `e_msgf`.
    pub fn pushPrint(list: *MsgList, a: Allocator, kind: MsgKind, range: Range, comptime fmt: []const u8, args: anytype) Allocator.Error!void {
        try list.push(a, kind, range, try a.print(fmt, args));
    }

    /// `e_msg_list_concat_in_place`: `to_push`'s messages moved to the end.
    pub fn concatInPlace(dst: *MsgList, to_push: *MsgList) void {
        if (dst.last != null and to_push.first != null) {
            if (dst.last) |l| l.next = to_push.first;
            dst.last = to_push.last;
            dst.count += to_push.count;
            if (@backingInt(to_push.max_kind) > @backingInt(dst.max_kind)) dst.max_kind = to_push.max_kind;
        } else if (to_push.first != null) {
            dst.* = to_push.*;
        }
        to_push.* = .{};
    }

    /// `e_msg_list_copy`.
    pub fn copy(src: *const MsgList, a: Allocator) Allocator.Error!MsgList {
        var dst: MsgList = .{};
        var it = src.first;
        while (it) |m| : (it = m.next) try dst.push(a, m.kind, m.range, m.text);
        return dst;
    }
};

/// `E_Value`: a register-sized value, read through its views.
pub const Value = extern union {
    u512: [8]u64,
    u256: [4]u64,
    u128: [2]u64,
    bytes: [64]u8,
    int: u64,
    sint: i64,
    float64: f64,
    float32: f32,

    pub const zero: Value = .{ .u512 = @splat(0) };

    /// `e_value_u64`.
    pub fn fromU64(v: u64) Value {
        var r = zero;
        r.int = v;
        return r;
    }
};

/// `E_SpaceKind`: what a space's value is an offset into.
pub const SpaceKind = struct {
    pub const null_kind: u64 = 0;
    pub const file: u64 = 1;
    pub const file_system: u64 = 2;
    pub const hash_store_key: u64 = 3;
    pub const debug_constant_data: u64 = 4;
    pub const first_user_defined: u64 = 5;
};

/// `E_Space`: the space an evaluation's value is a key into (process
/// memory, a register block, the debug information's constant data).
pub const Space = extern struct {
    kind: u64 = 0,
    u64s: [3]u64 = @splat(0),

    /// `e_space_make`.
    pub fn make(kind: u64) Space {
        return .{ .kind = kind };
    }

    /// `e_space_match`.
    pub fn eql(a: Space, b: Space) bool {
        return a.kind == b.kind and std.mem.eql(u64, &a.u64s, &b.u64s);
    }
};

/// `E_TypeKeyKind`.
pub const TypeKeyKind = enum(u32) { null, basic, ext, cons, reg };

/// `E_TypeKey`: names a type. `u32s[0]` is the type kind (basic, ext,
/// cons) or the architecture (reg); `u32s[1]` the type index in its debug
/// information (ext), the register code (reg), or the constructed type's
/// number (cons); `u32s[2]` the debug information's number, from 1 (ext).
pub const TypeKey = extern struct {
    kind: TypeKeyKind = .null,
    u32s: [3]u32 = @splat(0),

    /// `e_type_key_zero`.
    pub const zero: TypeKey = .{};

    /// `e_type_key_match`.
    pub fn eql(a: TypeKey, b: TypeKey) bool {
        return a.kind == b.kind and std.mem.eql(u32, &a.u32s, &b.u32s);
    }

    pub fn isZero(k: TypeKey) bool {
        return k.eql(zero);
    }
};

/// `E_TypeKeyList`, as a slice.
pub const TypeKeyList = []const TypeKey;

/// `E_Token`.
pub const Token = struct {
    kind: TokenKind = .null,
    range: Range = .{},
};

/// `E_Mode`.
pub const Mode = enum(u8) { null, value, offset };

/// `E_Expr`: a node of an expression tree.
pub const Expr = struct {
    first: *Expr,
    last: *Expr,
    next: *Expr,
    prev: *Expr,
    ref: *Expr,
    range: Range = .{},
    kind: ExprKind = .nil,
    mode: Mode = .null,
    space: Space = .{},
    type_key: TypeKey = .{},
    value: Value = .zero,
    string: []const u8 = "",
    qualifier: []const u8 = "",
    disambiguator: []const u8 = "",
    bytecode: []const u8 = "",

    pub fn isNil(e: *const Expr) bool {
        return e == expr_nil;
    }
};

var expr_nil_storage: Expr = .{
    .first = &expr_nil_storage,
    .last = &expr_nil_storage,
    .next = &expr_nil_storage,
    .prev = &expr_nil_storage,
    .ref = &expr_nil_storage,
};
/// `e_expr_nil`.
pub const expr_nil: *Expr = &expr_nil_storage;

/// `E_Parse`.
pub const Parse = struct {
    tokens: []const Token = &.{},
    /// The index of the token after what was parsed.
    last_token: usize = 0,
    expr: *Expr = expr_nil,
    last_expr: *Expr = expr_nil,
    msgs: MsgList = .{},
};

/// `E_IRExtKind`: the IR's operations past RDI's bytecode.
pub const IrExtKind = struct {
    pub const bytecode: EvalOp = @fromBackingInt(EvalOp.count);
    pub const set_space: EvalOp = @fromBackingInt(EvalOp.count + 1);
    pub const set_base_off: EvalOp = @fromBackingInt(EvalOp.count + 2);
    pub const set_tls_off: EvalOp = @fromBackingInt(EvalOp.count + 3);
    pub const count = EvalOp.count + 4;
};

/// `E_IRNode`: a node of an IR tree.
pub const IrNode = struct {
    first: *IrNode,
    last: *IrNode,
    next: *IrNode,
    op: EvalOp = .stop,
    space: Space = .{},
    string: []const u8 = "",
    value: Value = .zero,

    pub fn isNil(n: *const IrNode) bool {
        return n == irnode_nil;
    }
};

var irnode_nil_storage: IrNode = .{ .first = &irnode_nil_storage, .last = &irnode_nil_storage, .next = &irnode_nil_storage };
/// `e_irnode_nil`.
pub const irnode_nil: *IrNode = &irnode_nil_storage;

/// `E_IRTreeAndType`.
pub const IrTreeAndType = struct {
    root: *IrNode = irnode_nil,
    type_key: TypeKey = .{},
    user_data: ?*anyopaque = null,
    mode: Mode = .null,
    auto_hook: bool = false,
    msgs: MsgList = .{},
    prev: ?*const IrTreeAndType = null,
};

/// `E_Op`.
pub const Op = struct {
    next: ?*Op = null,
    opcode: EvalOp = .stop,
    value: Value = .zero,
    string: []const u8 = "",
};

/// `E_OpList`.
pub const OpList = struct {
    first: ?*Op = null,
    last: ?*Op = null,
    op_count: u64 = 0,
    encoded_size: u64 = 0,
};

/// `E_Interpretation`.
pub const Interpretation = struct {
    value: Value = .zero,
    space: Space = .{},
    code: InterpretationCode = .good,
    /// The bytes of the value that are not known, one bit for each.
    unknown: u64 = 0,
    /// It is from what a function was given, inferred from the code (#632).
    inferred: bool = false,
};

/// `E_Eval`: an evaluation's artifacts at every stage.
pub const Eval = struct {
    key: Key = .{},
    parent_key: Key = .{},
    string: []const u8 = "",
    expr: *Expr = expr_nil,
    irtree: IrTreeAndType = .{},
    bytecode: []const u8 = "",
    code: InterpretationCode = .good,
    value: Value = .zero,
    space: Space = .{},
    /// As `Interpretation.unknown`.
    unknown: u64 = 0,
    /// As `Interpretation.inferred`: shown as a guess, and not edited.
    inferred: bool = false,
    msgs: MsgList = .{},
    /// Not the reference's: a row of an expansion that is no value but says
    /// this of the rows before it.
    note: []const u8 = "",

    /// `e_eval_nil`.
    pub const nil: Eval = .{};
};

/// `E_MemberKind`.
pub const MemberKind = enum(u8) {
    null,
    data_field,
    static_data,
    method,
    static_method,
    virtual_method,
    vtable_ptr,
    base,
    virtual_base,
    nested_type,
    padding,
};

/// `E_TypeFlags`.
pub const TypeFlags = u32;
pub const TypeFlag = struct {
    pub const @"const": TypeFlags = 1 << 0;
    pub const @"volatile": TypeFlags = 1 << 1;
    pub const restrict: TypeFlags = 1 << 2;
    pub const is_plain_text: TypeFlags = 1 << 3;
    pub const is_code_text: TypeFlags = 1 << 4;
    pub const is_path_text: TypeFlags = 1 << 5;
    pub const is_not_text: TypeFlags = 1 << 6;
    pub const is_not_editable: TypeFlags = 1 << 7;
    pub const editable_children: TypeFlags = 1 << 8;
    pub const inherited_by_members: TypeFlags = 1 << 9;
    pub const inherited_by_elements: TypeFlags = 1 << 10;
    pub const array_like_expansion: TypeFlags = 1 << 11;
    pub const stub_single_line_expansion: TypeFlags = 1 << 12;
};

/// `E_Member`.
pub const Member = struct {
    kind: MemberKind = .null,
    type_key: TypeKey = .{},
    name: []const u8 = "",
    off: u64 = 0,
    inheritance_key_chain: TypeKeyList = &.{},
};

/// `E_EnumVal`.
pub const EnumVal = struct {
    name: []const u8 = "",
    val: u64 = 0,
};

/// `E_IRExt`.
pub const IrExt = struct { user_data: ?*anyopaque = null };

/// `E_TypeExpandInfo`.
pub const TypeExpandInfo = struct {
    user_data: ?*anyopaque = null,
    expr_count: u64 = 0,
};

pub const Error = Allocator.Error;

/// `E_TYPE_IREXT_FUNCTION_SIG`.
pub const IrExtFn = *const fn (c: *Ctx, a: Allocator, expr: *Expr, irtree: *const IrTreeAndType) Error!IrExt;
/// `E_TYPE_ACCESS_FUNCTION_SIG`.
pub const AccessFn = *const fn (c: *Ctx, a: Allocator, overridden: ?*const IrTreeAndType, expr: *Expr, lhs_irtree: *const IrTreeAndType) Error!IrTreeAndType;
/// `E_TYPE_EXPAND_INFO_FUNCTION_SIG`.
pub const ExpandInfoFn = *const fn (c: *Ctx, a: Allocator, eval: Eval, filter: []const u8) Error!TypeExpandInfo;
/// `E_TYPE_EXPAND_RANGE_FUNCTION_SIG`: fills `out`, one evaluation per index.
pub const ExpandRangeFn = *const fn (c: *Ctx, a: Allocator, user_data: ?*anyopaque, eval: Eval, filter: []const u8, idx_range: Range, out: []Eval) Error!void;
/// `E_TYPE_EXPAND_ID_FROM_NUM_FUNCTION_SIG`.
pub const ExpandIdFromNumFn = *const fn (user_data: ?*anyopaque, num: u64) u64;
/// `E_TYPE_EXPAND_NUM_FROM_ID_FUNCTION_SIG`.
pub const ExpandNumFromIdFn = *const fn (user_data: ?*anyopaque, id: u64) u64;

/// `E_TypeExpandRule`. Where `info` is set and another hook is null, the
/// default is meant: the default range, the identity numbering.
pub const TypeExpandRule = struct {
    info: ?ExpandInfoFn = null,
    range: ?ExpandRangeFn = null,
    id_from_num: ?ExpandIdFromNumFn = null,
    num_from_id: ?ExpandNumFromIdFn = null,
};

/// `E_Type`: a type unpacked from its key. `members`, `enum_vals`,
/// `param_type_keys` and `args` are null where the kind has none, as the
/// reference's pointers are.
pub const Type = struct {
    kind: TypeKind = .null,
    flags: TypeFlags = 0,
    name: []const u8 = "",
    byte_size: u64 = 0,
    count: u64 = 0,
    depth: u64 = 0,
    off: u32 = 0,
    arch: Arch = .null,
    direct_type_key: TypeKey = .{},
    owner_type_key: TypeKey = .{},
    param_type_keys: ?[]const TypeKey = null,
    members: ?[]const Member = null,
    enum_vals: ?[]const EnumVal = null,
    args: ?[]const *Expr = null,
    irext: ?IrExtFn = null,
    access: ?AccessFn = null,
    expand: TypeExpandRule = .{},

    /// `e_type_nil`.
    pub const nil: Type = .{};
};

/// `E_ConsTypeParams`: what a constructed type is made of.
pub const ConsTypeParams = struct {
    arch: Arch = .null,
    kind: TypeKind = .null,
    flags: TypeFlags = 0,
    name: []const u8 = "",
    direct_key: TypeKey = .{},
    count: u64 = 0,
    depth: u64 = 0,
    members: ?[]const Member = null,
    enum_vals: ?[]const EnumVal = null,
    args: ?[]const *Expr = null,
    irext: ?IrExtFn = null,
    access: ?AccessFn = null,
    expand: TypeExpandRule = .{},
};

/// `E_DbgInfo`: one module's debug information.
pub const DbgInfo = struct {
    rdi: *const rstd.rdi.Parsed = &rdi_nil,
    name: []const u8 = "",
};

/// `rdi_parsed_nil`: no debug information.
pub const rdi_nil: rstd.rdi.Parsed = .{};

/// `E_Module`: a module loaded into the process.
pub const Module = struct {
    vaddr_range: Range = .{},
    /// The module's debug information's number in the context, from 1.
    dbg_info_num: u32 = 0,
    arch: Arch = .null,
    space: Space = .{},
    name: []const u8 = "",
    /// Names its addresses where its debug information does not.
    namer: ?Namer = null,
};

/// `E_SpaceRangeFlags`.
pub const SpaceRangeFlag = struct {
    pub const any_byte_bad: u32 = 1 << 0;
    pub const any_byte_changed: u32 = 1 << 1;
    pub const stale: u32 = 1 << 2;
};

/// `E_SpaceRangeInfo`.
pub const SpaceRangeInfo = struct {
    byte_bad_flags: ?[]u64 = null,
    byte_changed_flags: ?[]u64 = null,
    flags: u32 = 0,
};

test "nil nodes point at themselves" {
    try std.testing.expect(expr_nil.first == expr_nil and expr_nil.ref == expr_nil);
    try std.testing.expect(irnode_nil.next == irnode_nil);
}
