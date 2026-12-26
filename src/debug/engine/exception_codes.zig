//! The Windows exception codes the debugger knows by name, which a
//! project's filters turn on or off: on, a first-chance exception of the
//! code stops the program; off, it goes to the program, and stops it only
//! if the program does not handle it. Ported from the RAD Debugger's
//! `D_ExceptionCodeKind` tables (`dbg_engine/generated/dbg_engine.meta.c`,
//! from `W32_ExceptionCodeKindTable`) at d33d0a49 (MIT; Epic Games Tools),
//! the Windows codes alone; copied from that generated file, not edited.
//! The two of C++ after them are RIPTIDE's (#862).

const std = @import("std");

pub const Kind = struct {
    /// The setting's name after `win32_`.
    name: []const u8,
    code: u32,
    /// Whether it stops by default.
    default: bool,
    display: []const u8,
};

/// MSVC's `throw`, and that of GCC and Clang on MinGW (`STATUS_GCC_THROW`).
const cpp_throw: u32 = 0xe06d7363;
const gnu_throw: u32 = 0x20474343;

/// Whether `code` is a C++ exception's, whose `throw` cannot go on where
/// the program is not given it.
pub fn isThrow(code: u32) bool {
    return code == cpp_throw or code == gnu_throw;
}

/// Kind `i + 1` of the reference, its kind 0 being none; then RIPTIDE's.
pub const kinds = [_]Kind{
    .{ .name = "ctrl_c", .code = 0x40010005, .default = true, .display = "Control-C" },
    .{ .name = "ctrl_break", .code = 0x40010008, .default = true, .display = "Control-Break" },
    .{ .name = "win_rt_originate_error", .code = 0x40080201, .default = false, .display = "WinRT Originate Error" },
    .{ .name = "win_rt_transform_error", .code = 0x40080202, .default = false, .display = "WinRT Transform Error" },
    .{ .name = "rpc_call_cancelled", .code = 0x0000071a, .default = false, .display = "RPC Call Cancelled" },
    .{ .name = "datatype_misalignment", .code = 0x80000002, .default = false, .display = "Data Type Misalignment" },
    .{ .name = "access_violation", .code = 0xc0000005, .default = true, .display = "Access Violation" },
    .{ .name = "in_page_error", .code = 0xc0000006, .default = false, .display = "In Page Error" },
    .{ .name = "invalid_handle", .code = 0xc0000008, .default = true, .display = "Invalid Handle Specified" },
    .{ .name = "not_enough_quota", .code = 0xc0000017, .default = false, .display = "Not Enough Quota" },
    .{ .name = "illegal_instruction", .code = 0xc000001d, .default = false, .display = "Illegal Instruction" },
    .{ .name = "cannot_continue_exception", .code = 0xc0000025, .default = false, .display = "Cannot Continue From Exception" },
    .{ .name = "invalid_exception_disposition", .code = 0xc0000026, .default = false, .display = "Invalid Exception Disposition Returned By Handler" },
    .{ .name = "array_bounds_exceeded", .code = 0xc000008c, .default = false, .display = "Array Bounds Exceeded" },
    .{ .name = "floating_point_denormal_operand", .code = 0xc000008d, .default = false, .display = "Floating-Point Denormal Operand" },
    .{ .name = "floating_point_division_by_zero", .code = 0xc000008e, .default = false, .display = "Floating-Point Division By Zero" },
    .{ .name = "floating_point_inexact_result", .code = 0xc000008f, .default = false, .display = "Floating-Point Inexact Result" },
    .{ .name = "floating_point_invalid_operation", .code = 0xc0000090, .default = false, .display = "Floating-Point Invalid Operation" },
    .{ .name = "floating_point_overflow", .code = 0xc0000091, .default = false, .display = "Floating-Point Overflow" },
    .{ .name = "floating_point_stack_check", .code = 0xc0000092, .default = false, .display = "Floating-Point Stack Check" },
    .{ .name = "floating_point_underflow", .code = 0xc0000093, .default = false, .display = "Floating-Point Underflow" },
    .{ .name = "integer_division_by_zero", .code = 0xc0000094, .default = false, .display = "Integer Division By Zero" },
    .{ .name = "integer_overflow", .code = 0xc0000095, .default = false, .display = "Integer Overflow" },
    .{ .name = "privileged_instruction", .code = 0xc0000096, .default = false, .display = "Privileged Instruction" },
    .{ .name = "stack_overflow", .code = 0xc00000fd, .default = false, .display = "Stack Overflow" },
    .{ .name = "unable_to_locate_dll", .code = 0xc0000135, .default = false, .display = "Unable To Locate DLL" },
    .{ .name = "ordinal_not_found", .code = 0xc0000138, .default = false, .display = "Ordinal Not Found" },
    .{ .name = "entry_point_not_found", .code = 0xc0000139, .default = false, .display = "Entry Point Not Found" },
    .{ .name = "dll_initialization_failed", .code = 0xc0000142, .default = false, .display = "DLL Initialization Failed" },
    .{ .name = "floating_point_sse_multiple_faults", .code = 0xc00002b4, .default = false, .display = "Floating Point SSE Multiple Faults" },
    .{ .name = "floating_point_sse_multiple_traps", .code = 0xc00002b5, .default = false, .display = "Floating Point SSE Multiple Traps" },
    .{ .name = "assertion_failed", .code = 0xc0000420, .default = true, .display = "Assertion Failed" },
    .{ .name = "module_not_found", .code = 0xc06d007e, .default = false, .display = "Module Not Found" },
    .{ .name = "procedure_not_found", .code = 0xc06d007f, .default = false, .display = "Procedure Not Found" },
    .{ .name = "sanitizer_error_detected", .code = 0xe073616e, .default = true, .display = "Sanitizer Error Detected" },
    .{ .name = "sanitizer_raw_access_violation", .code = 0xe0736171, .default = false, .display = "Sanitizer Raw Access Violation" },
    .{ .name = "directx_debug_layer", .code = 0x0000087a, .default = true, .display = "DirectX Debug Layer" },
    .{ .name = "cpp_exception", .code = cpp_throw, .default = false, .display = "C++ Exception" },
    .{ .name = "gnu_cpp_exception", .code = gnu_throw, .default = false, .display = "C++ Exception (GCC or Clang)" },
};

/// A bit for each kind, by its index in `kinds`.
pub const Filters = std.bit_set.Integer(kinds.len);

/// The kinds that stop by default.
pub fn defaults() Filters {
    var f: Filters = .empty;
    for (kinds, 0..) |k, i| if (k.default) f.set(i);
    return f;
}

/// The index in `kinds` of `code`.
pub fn indexOf(code: u32) ?usize {
    for (kinds, 0..) |k, i| if (k.code == code) return i;
    return null;
}

/// The index in `kinds` of the setting `name` (`win32_` and the kind's).
pub fn indexOfSetting(name: []const u8) ?usize {
    if (!std.mem.startsWith(u8, name, setting_prefix)) return null;
    for (kinds, 0..) |k, i| if (std.mem.eql(u8, k.name, name[setting_prefix.len..])) return i;
    return null;
}

pub const setting_prefix = "win32_";

/// `rd_string_from_exception_code`: the name of `code`, empty if unknown.
pub fn display(code: u32) []const u8 {
    const i = indexOf(code) orelse return "";
    return kinds[i].display;
}

/// Whether a first-chance exception of `code` stops the program: its
/// kind is on in `filters`; an unknown code never does.
pub fn stops(filters: Filters, code: u32) bool {
    const i = indexOf(code) orelse return false;
    return filters.isSet(i);
}
