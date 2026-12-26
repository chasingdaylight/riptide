//! The evaluator's tables: token kinds, type kinds with their basic names
//! and sizes, expression kinds with their operators, and interpretation
//! codes. Ported from the RAD Debugger's `eval/eval.mdesk` (whose metagen
//! writes `eval/generated/eval.meta.h` and `eval.meta.c`) at d33d0a49 (MIT;
//! Epic Games Tools); written out here by hand as plain data, not generated.

const EvalOp = @import("rstd").rdi.eval.EvalOp;

/// `E_TokenKind`.
pub const TokenKind = enum(u8) {
    null,
    identifier,
    numeric,
    string_literal,
    char_literal,
    symbol,
    comment,

    /// `e_token_kind_strings`.
    pub fn name(k: TokenKind) []const u8 {
        return switch (k) {
            .null => "Null",
            .identifier => "Identifier",
            .numeric => "Numeric",
            .string_literal => "StringLiteral",
            .char_literal => "CharLiteral",
            .symbol => "Symbol",
            .comment => "Comment",
        };
    }
};

/// `E_TypeKind`, in `E_TypeKindTable`'s order.
pub const TypeKind = enum(u32) {
    null,
    void,
    handle,
    hresult,
    char8,
    char16,
    char32,
    uchar8,
    uchar16,
    uchar32,
    u8,
    u16,
    u32,
    u64,
    u128,
    u256,
    u512,
    s8,
    s16,
    s32,
    s64,
    s128,
    s256,
    s512,
    bool,
    f16,
    f32,
    f32pp,
    f48,
    f64,
    f80,
    f128,
    complex_f32,
    complex_f64,
    complex_f80,
    complex_f128,
    modifier,
    ptr,
    lref,
    rref,
    array,
    function,
    method,
    member_ptr,
    @"struct",
    class,
    @"union",
    @"enum",
    alias,
    incomplete_struct,
    incomplete_union,
    incomplete_class,
    incomplete_enum,
    bitfield,
    variadic,
    set,
    lens,
    lens_spec,
    meta_expr,
    meta_display_name,
    meta_description,

    pub const count = 61;
    pub const first_basic: TypeKind = .void;
    pub const last_basic: TypeKind = .complex_f128;
    pub const first_integer: TypeKind = .char8;
    pub const last_integer: TypeKind = .s512;
    pub const first_signed1: TypeKind = .char8;
    pub const last_signed1: TypeKind = .char32;
    pub const first_signed2: TypeKind = .s8;
    pub const last_signed2: TypeKind = .s512;
    pub const first_incomplete: TypeKind = .incomplete_struct;
    pub const last_incomplete: TypeKind = .incomplete_enum;
    pub const first_meta: TypeKind = .meta_expr;
    pub const last_meta: TypeKind = .meta_description;

    /// Whether `first <= k <= last`.
    pub fn within(k: TypeKind, first: TypeKind, last: TypeKind) bool {
        return @backingInt(first) <= @backingInt(k) and @backingInt(k) <= @backingInt(last);
    }

    pub fn isBasic(k: TypeKind) bool {
        return k.within(first_basic, last_basic);
    }

    pub fn isMeta(k: TypeKind) bool {
        return k.within(first_meta, last_meta);
    }

    /// `e_type_kind_basic_string_table`.
    pub fn basicString(k: TypeKind) []const u8 {
        return basic_strings[@backingInt(k)];
    }

    /// `e_type_kind_basic_byte_size_table`; 0xFF means address-sized.
    pub fn basicByteSize(k: TypeKind) u8 {
        return basic_byte_sizes[@backingInt(k)];
    }

    /// The kind of `v`, `null` past the known kinds.
    pub fn fromInt(v: u32) TypeKind {
        return if (v < count) @fromBackingInt(v) else .null;
    }
};

const basic_strings = [TypeKind.count][]const u8{
    "",                 "void",     "HANDLE",          "HRESULT",         "char8",
    "char16",           "char32",   "uchar8",          "uchar16",         "uchar32",
    "uint8",            "uint16",   "uint32",          "uint64",          "uint128",
    "uint256",          "uint512",  "int8",            "int16",           "int32",
    "int64",            "int128",   "int256",          "int512",          "bool",
    "float16",          "float32",  "float32PP",       "float48",         "float64",
    "float80",          "float128", "complex_float32", "complex_float64", "complex_float80",
    "complex_float128", "modifier", "ptr",             "lref",            "rref",
    "array",            "function", "method",          "member_ptr",      "struct",
    "class",            "union",    "enum",            "typedef",         "struct",
    "union",            "class",    "enum",            "bitfield",        "variadic",
    "set",              "lens",     "lens_spec",       "meta_expr",       "meta_display_name",
    "meta_description",
};

const basic_byte_sizes = [TypeKind.count]u8{
    0,  0,  0xFF, 4,  1,  2,  4,  1, 2, 4,
    1,  2,  4,    8,  16, 32, 64, 1, 2, 4,
    8,  16, 32,   64, 1,  2,  4,  4, 6, 8,
    10, 16, 8,    16, 20, 32, 0,  0, 0, 0,
    0,  0,  0,    0,  0,  0,  0,  0, 0, 0,
    0,  0,  0,    0,  0,  0,  0,  0, 0, 0,
    0,
};

/// `E_OpKind`.
pub const OpKind = enum(u8) { null, unary_prefix, binary };

/// `E_OpInfo`: how an expression kind is written.
pub const OpInfo = struct {
    kind: OpKind,
    precedence: i64,
    pre: []const u8,
    sep: []const u8,
    post: []const u8,
    chain: []const u8,
};

/// `E_ExprKind`, in `E_ExprKindTable`'s order.
pub const ExprKind = enum(u32) {
    nil,
    ref,
    array_index,
    member_access,
    deref,
    address,
    cast,
    sizeof,
    typeof,
    symbolof,
    byte_swap,
    pos,
    neg,
    log_not,
    bit_not,
    mul,
    div,
    mod,
    add,
    sub,
    lshift,
    rshift,
    less,
    ls_eq,
    grtr,
    gr_eq,
    eq_eq,
    nt_eq,
    bit_and,
    bit_xor,
    bit_or,
    log_and,
    log_or,
    ternary,
    call,
    leaf_bytecode,
    leaf_string_literal,
    leaf_u64,
    leaf_f64,
    leaf_f32,
    leaf_identifier,
    leaf_offset,
    leaf_value,
    leaf_file_path,
    type_ident,
    ptr,
    array,
    func,
    unsigned,
    define,

    pub const count = 50;

    /// `e_expr_kind_op_info_table`.
    pub fn opInfo(k: ExprKind) OpInfo {
        return op_infos[@backingInt(k)];
    }

    /// `e_expr_kind_strings`: the table's name ("ArrayIndex").
    pub fn name(k: ExprKind) []const u8 {
        return expr_kind_names[@backingInt(k)];
    }

    /// `e_opcode_from_expr_kind` (`eval/eval_core.c`): `stop` for none.
    pub fn opcode(k: ExprKind) EvalOp {
        return switch (k) {
            .neg => .neg,
            .log_not => .log_not,
            .bit_not => .bit_not,
            .mul => .mul,
            .div => .div,
            .mod => .mod,
            .add => .add,
            .sub => .sub,
            .lshift => .lshift,
            .rshift => .rshift,
            .less => .less,
            .ls_eq => .ls_eq,
            .grtr => .grtr,
            .gr_eq => .gr_eq,
            .eq_eq => .eq_eq,
            .nt_eq => .nt_eq,
            .bit_and => .bit_and,
            .bit_xor => .bit_xor,
            .bit_or => .bit_or,
            .log_and => .log_and,
            .log_or => .log_or,
            else => .stop,
        };
    }

    /// `e_expr_kind_is_comparison` (`eval/eval_core.c`).
    pub fn isComparison(k: ExprKind) bool {
        return switch (k) {
            .eq_eq, .nt_eq, .less, .grtr, .ls_eq, .gr_eq => true,
            else => false,
        };
    }
};

fn op(kind: OpKind, precedence: i64, pre: []const u8, sep: []const u8, post: []const u8, chain: []const u8) OpInfo {
    return .{ .kind = kind, .precedence = precedence, .pre = pre, .sep = sep, .post = post, .chain = chain };
}

const op_infos = [ExprKind.count]OpInfo{
    op(.null, 0, "", "", "", ""), // Nil
    op(.null, 0, "", "", "", ""), // Ref
    op(.null, 0, "", "[", "]", ""), // ArrayIndex
    op(.null, 0, "", ".", "", ""), // MemberAccess
    op(.unary_prefix, 2, "*", "", "", ""), // Deref
    op(.unary_prefix, 2, "&", "", "", ""), // Address
    op(.null, 1, "cast(", ")", "", ""), // Cast
    op(.unary_prefix, 1, "sizeof ", "", "", ""), // Sizeof
    op(.unary_prefix, 1, "typeof ", "", "", ""), // Typeof
    op(.unary_prefix, 1, "symbolof ", "", "", ""), // Symbolof
    op(.unary_prefix, 1, "bswap ", "", "", ""), // ByteSwap
    op(.unary_prefix, 2, "+", "", "", ""), // Pos
    op(.unary_prefix, 2, "-", "", "", ""), // Neg
    op(.unary_prefix, 2, "!", "", "", ""), // LogNot
    op(.unary_prefix, 2, "~", "", "", ""), // BitNot
    op(.binary, 3, "", " * ", "", ""), // Mul
    op(.binary, 3, "", " / ", "", ""), // Div
    op(.binary, 3, "", " % ", "", ""), // Mod
    op(.binary, 4, "", " + ", "", ""), // Add
    op(.binary, 4, "", " - ", "", ""), // Sub
    op(.binary, 5, "", " << ", "", ""), // LShift
    op(.binary, 5, "", " >> ", "", ""), // RShift
    op(.binary, 6, "", " < ", "", ""), // Less
    op(.binary, 6, "", " <= ", "", ""), // LsEq
    op(.binary, 6, "", " > ", "", ""), // Grtr
    op(.binary, 6, "", " >= ", "", ""), // GrEq
    op(.binary, 7, "", " == ", "", ""), // EqEq
    op(.binary, 7, "", " != ", "", ""), // NtEq
    op(.binary, 8, "", " & ", "", ""), // BitAnd
    op(.binary, 9, "", " ^ ", "", ""), // BitXor
    op(.binary, 10, "", " | ", "", ""), // BitOr
    op(.binary, 11, "", " && ", "", ""), // LogAnd
    op(.binary, 12, "", " || ", "", ""), // LogOr
    op(.null, 0, "", " ? ", "", " : "), // Ternary
    op(.null, 15, "", "(", ")", ", "), // Call
    op(.null, 0, "", "", "", ""), // LeafBytecode
    op(.null, 0, "", "", "", ""), // LeafStringLiteral
    op(.null, 0, "", "", "", ""), // LeafU64
    op(.null, 0, "", "", "", ""), // LeafF64
    op(.null, 0, "", "", "", ""), // LeafF32
    op(.null, 0, "", "", "", ""), // LeafIdentifier
    op(.null, 0, "", "", "", ""), // LeafOffset
    op(.null, 0, "", "", "", ""), // LeafValue
    op(.null, 0, "", "", "", ""), // LeafFilePath
    op(.null, 0, "", "", "", ""), // TypeIdent
    op(.null, 0, "", "", "", ""), // Ptr
    op(.null, 0, "", "", "", ""), // Array
    op(.null, 0, "", "", "", ""), // Func
    op(.null, 0, "unsigned ", "", "", ""), // Unsigned
    op(.binary, 13, "", " = ", "", ""), // Define
};

const expr_kind_names = [ExprKind.count][]const u8{
    "Nil",               "Ref",          "ArrayIndex", "MemberAccess", "Deref",          "Address",
    "Cast",              "Sizeof",       "Typeof",     "Symbolof",     "ByteSwap",       "Pos",
    "Neg",               "LogNot",       "BitNot",     "Mul",          "Div",            "Mod",
    "Add",               "Sub",          "LShift",     "RShift",       "Less",           "LsEq",
    "Grtr",              "GrEq",         "EqEq",       "NtEq",         "BitAnd",         "BitXor",
    "BitOr",             "LogAnd",       "LogOr",      "Ternary",      "Call",           "LeafBytecode",
    "LeafStringLiteral", "LeafU64",      "LeafF64",    "LeafF32",      "LeafIdentifier", "LeafOffset",
    "LeafValue",         "LeafFilePath", "TypeIdent",  "Ptr",          "Array",          "Func",
    "Unsigned",          "Define",
};

/// `E_InterpretationCode`.
pub const InterpretationCode = enum(u8) {
    good,
    divide_by_zero,
    bad_op,
    bad_op_types,
    bad_mem_read,
    bad_reg_read,
    bad_frame_base,
    bad_module_base,
    bad_tls_base,
    insufficient_stack_space,
    malformed_bytecode,
    /// Not the reference's: bytes of it are in no place.
    unknown_value,

    /// `e_interpretation_code_display_strings`.
    pub fn displayString(c: InterpretationCode) []const u8 {
        return switch (c) {
            .good => "",
            .divide_by_zero => "Cannot divide by zero.",
            .bad_op => "Invalid operation.",
            .bad_op_types => "Invalid operation types.",
            .bad_mem_read => "Failed memory read.",
            .bad_reg_read => "Failed register read.",
            .bad_frame_base => "Invalid frame base address.",
            .bad_module_base => "Invalid module base address.",
            .bad_tls_base => "Invalid thread-local storage base address.",
            .insufficient_stack_space => "Insufficient evaluation machine stack space.",
            .malformed_bytecode => "Malformed bytecode.",
            .unknown_value => "Not known here: the compiler kept it nowhere.",
        };
    }
};

comptime {
    if (@typeInfo(TypeKind).@"enum".field_names.len != TypeKind.count) @compileError("E_TypeKind count");
    if (@typeInfo(ExprKind).@"enum".field_names.len != ExprKind.count) @compileError("E_ExprKind count");
}
