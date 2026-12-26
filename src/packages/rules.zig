//! The rules a manifest's fields keep: names, platforms, addresses,
//! hashes and paths inside a package's folder.

const std = @import("std");

pub const max_name = 64;

/// Lowercase ASCII letters, digits and `-`, beginning with a letter.
pub fn isName(s: []const u8) bool {
    if (s.len == 0 or s.len > max_name or !std.ascii.isLower(s[0])) return false;
    for (s) |b| if (!std.ascii.isLower(b) and !std.ascii.isDigit(b) and b != '-') return false;
    return true;
}

/// The platform of a file for every machine: a font, a theme.
pub const any_platform = "any";

/// `ARCH-OS`, each part letters, digits and `_`: `x86_64-windows`; or `any`.
pub fn isPlatform(s: []const u8) bool {
    if (std.mem.eql(u8, s, any_platform)) return true;
    const dash = std.mem.findScalar(u8, s, '-') orelse return false;
    return isWord(s[0..dash]) and isWord(s[dash + 1 ..]);
}

fn isWord(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |b| if (!std.ascii.isAlphanumeric(b) and b != '_') return false;
    return true;
}

/// A name of an environment variable: letters, digits and `_`, not beginning with a digit.
pub fn isVariable(s: []const u8) bool {
    return isWord(s) and !std.ascii.isDigit(s[0]);
}

/// A file ending without its dot: letters and digits.
pub fn isFileEnding(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |b| if (!std.ascii.isAlphanumeric(b)) return false;
    return true;
}

/// `https://HOST/PATH`, with no spaces or control characters.
pub fn isHttpsUrl(s: []const u8) bool {
    const scheme = "https://";
    if (!std.ascii.startsWithIgnoreCase(s, scheme)) return false;
    for (s) |b| if (b <= ' ' or b == 0x7f) return false;
    const rest = s[scheme.len..];
    const slash = std.mem.findScalar(u8, rest, '/') orelse return false;
    return slash != 0 and slash + 1 < rest.len;
}

/// The 32 bytes of 64 hexadecimal digits; null when `s` is not that.
pub fn parseSha256(s: []const u8) ?[32]u8 {
    if (s.len != 64) return null;
    var out: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, s) catch return null;
    return out;
}

/// A relative path that stays inside its folder: no drive, no root, no
/// `..`, no empty part; `/` or `\` between parts.
pub fn isInnerPath(s: []const u8) bool {
    if (s.len == 0 or s[0] == '/' or s[0] == '\\') return false;
    if (std.mem.findScalar(u8, s, ':') != null) return false;
    var it = std.mem.splitAny(u8, s, "/\\");
    while (it.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, "..") or std.mem.eql(u8, part, ".")) return false;
        for (part) |b| if (b < ' ') return false;
    }
    return true;
}
