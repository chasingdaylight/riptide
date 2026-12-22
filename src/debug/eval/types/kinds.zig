//! Type kinds: from RDI's, their type groups, and their classes. Ported
//! from the RAD Debugger's `eval/eval_types.c` ("Type Kind Enum
//! Functions") at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore lref rref

const rstd = @import("rstd");
const core = @import("../core.zig");

const TypeKind = core.TypeKind;
const RdiKind = rstd.rdi.types.TypeKind;
const EvalTypeGroup = core.EvalTypeGroup;

/// `e_type_kind_from_rdi`; `null` for kinds the evaluator has not
/// (`BF16`, the decimals).
pub fn fromRdi(k: RdiKind) TypeKind {
    return switch (k) {
        .void => .void,
        .handle => .handle,
        .hresult => .hresult,
        .char8 => .char8,
        .char16 => .char16,
        .char32 => .char32,
        .uchar8 => .uchar8,
        .uchar16 => .uchar16,
        .uchar32 => .uchar32,
        .u8 => .u8,
        .u16 => .u16,
        .u32 => .u32,
        .u64 => .u64,
        .u128 => .u128,
        .u256 => .u256,
        .u512 => .u512,
        .s8 => .s8,
        .s16 => .s16,
        .s32 => .s32,
        .s64 => .s64,
        .s128 => .s128,
        .s256 => .s256,
        .s512 => .s512,
        .bool => .bool,
        .f16 => .f16,
        .f32 => .f32,
        .f32pp => .f32pp,
        .f48 => .f48,
        .f64 => .f64,
        .f80 => .f80,
        .f128 => .f128,
        .complex_f32 => .complex_f32,
        .complex_f64 => .complex_f64,
        .complex_f80 => .complex_f80,
        .complex_f128 => .complex_f128,
        .modifier => .modifier,
        .ptr => .ptr,
        .lref => .lref,
        .rref => .rref,
        .array => .array,
        .function => .function,
        .method => .method,
        .member_ptr => .member_ptr,
        .@"struct" => .@"struct",
        .class => .class,
        .@"union" => .@"union",
        .@"enum" => .@"enum",
        .alias => .alias,
        .incomplete_struct => .incomplete_struct,
        .incomplete_union => .incomplete_union,
        .incomplete_class => .incomplete_class,
        .incomplete_enum => .incomplete_enum,
        .bitfield => .bitfield,
        .variadic => .variadic,
        else => .null,
    };
}

/// `e_member_kind_from_rdi`.
pub fn memberKindFromRdi(k: rstd.rdi.types.MemberKind) core.MemberKind {
    return switch (k) {
        .data_field => .data_field,
        .static_data => .static_data,
        .method => .method,
        .static_method => .static_method,
        .virtual_method => .virtual_method,
        .vtable_ptr => .vtable_ptr,
        .base => .base,
        .virtual_base => .virtual_base,
        .nested_type => .nested_type,
        else => .null,
    };
}

/// `e_type_group_from_kind`.
pub fn typeGroup(k: TypeKind) EvalTypeGroup {
    return switch (k) {
        .handle, .uchar8, .uchar16, .uchar32, .u8, .u16, .u32, .u64, .u128, .u256, .u512, .ptr, .lref, .rref, .function, .method, .member_ptr => .u,
        .char8, .char16, .char32, .s8, .s16, .s32, .s64, .s128, .s256, .s512, .bool => .s,
        .f32 => .f32,
        .f64 => .f64,
        else => .other,
    };
}

/// `e_type_kind_is_integer`.
pub fn isInteger(k: TypeKind) bool {
    return k.within(TypeKind.first_integer, TypeKind.last_integer);
}

/// `e_type_kind_is_signed`.
pub fn isSigned(k: TypeKind) bool {
    return k.within(TypeKind.first_signed1, TypeKind.last_signed1) or k.within(TypeKind.first_signed2, TypeKind.last_signed2);
}

/// `e_type_kind_is_basic_or_enum`.
pub fn isBasicOrEnum(k: TypeKind) bool {
    return k.isBasic() or k == .@"enum";
}

/// `e_type_kind_is_pointer_or_ref`.
pub fn isPointerOrRef(k: TypeKind) bool {
    return k == .ptr or k == .lref or k == .rref;
}
