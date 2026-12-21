//! Box keys: a hash of a string, seeded by the key of an ancestor. In a key
//! string, what follows `##` is hashed but not shown, and `###` makes what
//! follows it the whole of what is hashed.
//!
//! After `UI_Key`, `ui_hash_part_from_key_string`,
//! `ui_display_part_from_key_string`, `ui_key_zero`, `ui_key_make`,
//! `ui_key_from_string`, `ui_key_from_stringf` and `ui_key_match`
//! (`src/ui/ui_core.h`, `ui_core.c`) and `u64_hash_from_seed_str8`
//! (`src/base/base_strings.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// `UI_Key`. The zero key is a box without identity across frames.
pub const Key = struct {
    v: u64 = 0,

    pub const zero: Key = .{};

    /// `ui_key_make`
    pub fn make(v: u64) Key {
        return .{ .v = v };
    }

    /// `ui_key_match`
    pub fn eql(a: Key, b: Key) bool {
        return a.v == b.v;
    }

    pub fn isZero(self: Key) bool {
        return self.v == 0;
    }

    /// The hash part of `string` seeded by `seed`; the zero key for an
    /// empty string (`ui_key_from_string`). XXH3, as the reference.
    pub fn fromString(seed: Key, string: []const u8) Key {
        if (string.len == 0) return .zero;
        return .{ .v = std.hash.XxHash3.hash(seed.v, hashPart(string)) };
    }

    /// `ui_key_from_stringf`; the string is formatted in `scratch`.
    pub fn fromPrint(scratch: Allocator, seed: Key, comptime fmt: []const u8, args: anytype) Allocator.Error!Key {
        const s = try scratch.print(fmt, args);
        defer scratch.free(s);
        return fromString(seed, s);
    }
};

/// From the first `###` on, if there is one; else the whole string
/// (`ui_hash_part_from_key_string`).
pub fn hashPart(string: []const u8) []const u8 {
    const pos = std.mem.find(u8, string, "###") orelse return string;
    return string[pos..];
}

/// Up to the first `##` (`ui_display_part_from_key_string`).
pub fn displayPart(string: []const u8) []const u8 {
    const pos = std.mem.find(u8, string, "##") orelse return string;
    return string[0..pos];
}
