//! The strings of single values: characters, integers in a radix, floats,
//! booleans, addresses and HRESULTs. Ported from the RAD Debugger's
//! `eval_visualization/eval_visualization_core.c` ("leaf
//! stringification") and `str8_from_u64`, `str8_from_s64` of
//! `base/base_strings.c` at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore irtree lref rref

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("../types/keys.zig");
const ops = @import("../types/ops.zig");
const viz = @import("core.zig");
const hresult = @import("hresult.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const StringFlag = viz.StringFlag;

/// `ev_string_from_ascii_value`: a C escape, the character itself, or
/// empty where it is not printable.
pub fn stringFromAsciiValue(a: Allocator, val: u8) Allocator.Error![]const u8 {
    return switch (val) {
        0x00 => "\\0",
        0x07 => "\\a",
        0x08 => "\\b",
        0x0c => "\\f",
        0x0a => "\\n",
        0x0d => "\\r",
        0x09 => "\\t",
        0x0b => "\\v",
        0x3f => "\\?",
        '"' => "\\\"",
        '\'' => "\\'",
        '\\' => "\\\\",
        else => if (32 <= val and val < 255) try a.dupe(u8, &.{val}) else "",
    };
}

/// `str8_from_u64`: `0x`, `0o` or `0b` before radixes 16, 8 and 2, and
/// leading zeros up to `min_digits` (which the reference takes as a byte).
/// Its digit group separators are left out: every caller here passes none.
pub fn stringFromU64(a: Allocator, v: u64, radix: u32, min_digits: u32) Allocator.Error![]const u8 {
    const prefix: []const u8 = switch (radix) {
        16 => "0x",
        8 => "0o",
        2 => "0b",
        else => "",
    };
    var digits: [64]u8 = undefined;
    const r: u8 = @intCast(std.math.clamp(radix, 2, 36));
    const n = std.fmt.printInt(&digits, v, r, .lower, .{});
    const min: usize = @as(u8, @truncate(min_digits));
    const zeros = if (min > n) min - n else 0;
    const out = try a.alloc(u8, prefix.len + zeros + n);
    @memcpy(out[0..prefix.len], prefix);
    @memset(out[prefix.len..][0..zeros], '0');
    @memcpy(out[prefix.len + zeros ..], digits[0..n]);
    return out;
}

/// `str8_from_s64`: a minus before the digits of a negative number.
pub fn stringFromS64(a: Allocator, v: i64, radix: u32, min_digits: u32) Allocator.Error![]const u8 {
    if (v >= 0) return stringFromU64(a, @intCast(v), radix, min_digits);
    const digits = try stringFromU64(a, 0 -% @as(u64, @bitCast(v)), radix, min_digits);
    return std.fmt.allocPrint(a, "-{s}", .{digits});
}

/// `ev_string_from_simple_typed_eval`: the string of a value of a basic
/// type, a pointer or a function; empty for any other.
pub fn simpleTypedEval(c: *Ctx, a: Allocator, params: *const viz.StringParams, eval: core.Eval) Error![]const u8 {
    const type_key = try ops.unwrap(c, eval.irtree.type_key, ops.Unwrap.all_decorative & ~ops.Unwrap.enums);
    const kind = keys.kindFromKey(type_key);
    const v = eval.value;
    const radix = params.radix;
    const digits = params.min_digits;
    return switch (kind) {
        .handle => stringFromS64(a, v.sint, radix, digits),
        .hresult => hresultString(a, params, v.int),
        .char8, .char16, .char32, .uchar8, .uchar16, .uchar32 => {
            const unsigned = kind.within(.uchar8, .uchar32);
            const char_str = if (params.flags & StringFlag.disable_chars == 0) try stringFromAsciiValue(a, @truncate(v.int)) else "";
            const imm = if (unsigned) try stringFromU64(a, v.int, radix, digits) else try stringFromS64(a, v.sint, radix, digits);
            if (char_str.len == 0) return imm;
            if (params.flags & StringFlag.read_only_display_rules != 0) return std.fmt.allocPrint(a, "'{s}' ({s})", .{ char_str, imm });
            return std.fmt.allocPrint(a, "'{s}'", .{char_str});
        },
        .s8 => stringFromS64(a, @as(i8, @bitCast(v.bytes[0])), radix, digits),
        .s16 => stringFromS64(a, @as(i16, @bitCast(v.bytes[0..2].*)), radix, digits),
        .s32 => stringFromS64(a, @as(i32, @bitCast(v.bytes[0..4].*)), radix, digits),
        .s64 => stringFromS64(a, v.sint, radix, digits),
        .u8 => stringFromU64(a, v.bytes[0], radix, digits),
        .u16 => stringFromU64(a, @as(u16, @bitCast(v.bytes[0..2].*)), radix, digits),
        .u32 => stringFromU64(a, @as(u32, @bitCast(v.bytes[0..4].*)), radix, digits),
        .u64 => stringFromU64(a, v.int, radix, digits),
        .u128 => std.fmt.allocPrint(a, "{s}:{s}", .{ try stringFromU64(a, v.u128[0], radix, digits), try stringFromU64(a, v.u128[1], radix, digits) }),
        .f32 => floatString(a, v.float32, digits),
        .f64 => floatString(a, v.float64, digits),
        .bool => if (v.int != 0) "true" else "false",
        .ptr, .lref, .rref, .function => std.fmt.allocPrint(a, "0x{x}", .{v.int}),
        else => "",
    };
}

/// An HRESULT: with read-only display rules, its name and facility
/// before the number.
fn hresultString(a: Allocator, params: *const viz.StringParams, value: u64) Allocator.Error![]const u8 {
    if (params.flags & StringFlag.read_only_display_rules == 0) return stringFromS64(a, @bitCast(value), params.radix, params.min_digits);
    const code: u32 = @truncate(value);
    const facility = (code & 0x7ff0000) >> 16;
    const value_string = try stringFromS64(a, @bitCast(value), params.radix, params.min_digits);
    const facility_string = hresult.facilityName(facility);
    const error_string = hresult.codeName(code);
    const has_error = error_string.len != 0;
    const has_facility = facility_string.len != 0;
    return std.fmt.allocPrint(a, "{s}{s}{s}{s}{s}{s}{s}{s}", .{
        error_string,
        if (has_error) " " else "",
        if (has_facility) "[" else "",
        facility_string,
        if (has_facility) "] " else "",
        if (has_error) "(" else "",
        value_string,
        if (has_error) ")" else "",
    });
}

/// `%.*f` with `min_digits` places (16 where it is 0), less trailing
/// zeros but one after the point. Zig rounds the shortest digits of the
/// value where C rounds its exact digits; the two differ only past them.
fn floatString(a: Allocator, f: f64, min_digits: u32) Allocator.Error![]const u8 {
    const places: usize = if (min_digits != 0) min_digits else 16;
    const s = try std.fmt.allocPrint(a, "{d:.[1]}", .{ f, places });
    var chop: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const ch = s[s.len - 1 - i];
        if (ch != '0') {
            if (ch == '.' and chop > 0) chop -= 1;
            break;
        }
        chop += 1;
    }
    return s[0 .. s.len - chop];
}
