//! The few string conversions of the reference's base layer that the
//! evaluator needs and Zig's standard library does not have in the same
//! form: C escapes both ways, C-rule integers and its loose floats. Ported
//! from the RAD Debugger's `base/base_strings.c` (`raw_from_escaped_str8`,
//! `escaped_from_raw_str8`, `try_u64_from_str8_c_rules`, `f64_from_str8`)
//! at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");

const Allocator = std.mem.Allocator;

/// `raw_from_escaped_str8`: C escapes replaced by their bytes; a carriage
/// return dropped, and an unknown escape made a zero byte.
pub fn rawFromEscaped(a: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var idx: usize = 0;
    while (idx < s.len) : (idx += 1) {
        const b = s[idx];
        if (b == '\r') continue;
        if (b != '\\') {
            try out.append(a, b);
            continue;
        }
        const next: u8 = if (idx + 1 < s.len) s[idx + 1] else 0;
        try out.append(a, switch (next) {
            'a' => 0x07,
            'b' => 0x08,
            'e' => 0x1b,
            'f' => 0x0c,
            'n' => 0x0a,
            'r' => 0x0d,
            't' => 0x09,
            'v' => 0x0b,
            '\\', '\'', '"', '?' => next,
            else => 0,
        });
        idx += 1;
    }
    return out.toOwnedSlice(a);
}

/// `escaped_from_raw_str8`: control bytes, backslashes and quotes escaped;
/// zero bytes dropped.
pub fn escapedFromRaw(a: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |b| {
        const rep: []const u8 = switch (b) {
            0 => "",
            0x07 => "\\a",
            0x08 => "\\b",
            0x0c => "\\f",
            '\n' => "\\n",
            '\r' => "\\r",
            '\t' => "\\t",
            0x0b => "\\v",
            '\\' => "\\\\",
            '"' => "\\\"",
            else => {
                try out.append(a, b);
                continue;
            },
        };
        try out.appendSlice(a, rep);
    }
    return out.toOwnedSlice(a);
}

/// `try_u64_from_str8_c_rules`: `0x` hex, `0b` binary, a leading `0`
/// octal, else decimal; null where the digits do not fit the radix.
/// Overflow wraps, as the reference's `u64_from_str8`.
pub fn u64FromCRules(s: []const u8) ?u64 {
    var radix: u8 = 10;
    var prefix: usize = 0;
    if (s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X')) {
        radix = 16;
        prefix = 2;
    } else if (s.len >= 2 and s[0] == '0' and (s[1] == 'b' or s[1] == 'B')) {
        radix = 2;
        prefix = 2;
    } else if (s.len > 1 and s[0] == '0') {
        radix = 8;
        prefix = 1;
    }
    const digits = s[prefix..];
    if (digits.len == 0) return null;
    var v: u64 = 0;
    for (digits) |ch| {
        const d = std.fmt.charToDigit(ch, radix) catch return null;
        v = v *% radix +% d;
    }
    return v;
}

/// `f64_from_str8`: the digits, dots, `e`s and exponent signs of `s`
/// read as a float, its sign from its first byte; 0 where they do not
/// read.
pub fn f64FromStr(s: []const u8) f64 {
    if (s.len == 0) return 0;
    const sign: f64 = if (s[0] == '-') -1.0 else 1.0;
    var buf: [63]u8 = undefined;
    var n: usize = 0;
    var exp = false;
    for (s) |ch| {
        if (n >= buf.len) break;
        if (std.ascii.isDigit(ch) or ch == '.' or ch == 'e' or (exp and (ch == '+' or ch == '-'))) {
            buf[n] = ch;
            n += 1;
            exp = ch == 'e';
        }
    }
    return sign * atofPrefix(buf[0..n]);
}

/// `atof`: the longest prefix that reads as a float.
fn atofPrefix(s: []const u8) f64 {
    var end = s.len;
    while (end > 0) : (end -= 1) {
        if (std.fmt.parseFloat(f64, s[0..end])) |v| return v else |_| {}
    }
    return 0;
}

test "escapes round-trip and C-rule integers read" {
    const a = std.testing.allocator;
    const raw = try rawFromEscaped(a, "a\\n\\\"b\\x");
    defer a.free(raw);
    try std.testing.expectEqualSlices(u8, "a\n\"b\x00", raw);
    const esc = try escapedFromRaw(a, "q\"\t");
    defer a.free(esc);
    try std.testing.expectEqualStrings("q\\\"\\t", esc);
    try std.testing.expectEqual(@as(?u64, 255), u64FromCRules("0xff"));
    try std.testing.expectEqual(@as(?u64, 8), u64FromCRules("010"));
    try std.testing.expectEqual(@as(?u64, 5), u64FromCRules("0b101"));
    try std.testing.expectEqual(@as(?u64, null), u64FromCRules("12a"));
    try std.testing.expectEqual(@as(f64, 1.5), f64FromStr("1.5f"));
}

/// `str8_match` with `StringMatchFlag_RightSideSloppy`: the shorter
/// string's length of each compared.
pub fn matchSloppy(a: []const u8, b: []const u8) bool {
    const n = @min(a.len, b.len);
    return std.mem.eql(u8, a[0..n], b[0..n]);
}
