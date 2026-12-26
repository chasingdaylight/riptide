//! A value cell's text written to the debuggee: read as an expression of
//! the cell's type where that is a number or an enumerator, as text where
//! it is an array of characters or a pointer to them given in quotes, as an
//! address where it is a pointer. Ported from the RAD Debugger's
//! `rd_commit_eval_value_string` (`src/raddbg/raddbg_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! The settings' entries, which that function also writes, are the
//! views' (`watch/views.zig`).

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");

const Allocator = std.mem.Allocator;
const core = eval.core;
const bundles = eval.bundles;
const keys = eval.types.keys;
const kinds = eval.types.kinds;
const ops = eval.types.ops;
const TypeKind = core.TypeKind;

/// Whether a kind is one of the characters or integers text is made of.
fn isTextUnit(k: TypeKind) bool {
    return switch (k) {
        .char8, .char16, .char32, .uchar8, .uchar16, .uchar32 => true,
        else => kinds.isInteger(k),
    };
}

/// `string` written where `dst` is, in `dst`'s space; false where it is not
/// a place, or one that is a guess, its type takes no such text, or the write fails. An expression
/// that does not evaluate writes nothing, where the reference writes zero.
pub fn commit(c: *eval.Ctx, a: Allocator, dst: core.Eval, string_in: []const u8) core.Error!bool {
    if (dst.irtree.mode != .offset or dst.inferred) return false;
    const type_key = try ops.unwrap(c, dst.irtree.type_key, ops.Unwrap.all_decorative);
    const type_kind = keys.kindFromKey(type_key);
    const direct_key = try ops.unwrap(c, dst.irtree.type_key, ops.Unwrap.all);
    const direct_kind = keys.kindFromKey(direct_key);
    if (type_key.isZero()) return false;

    var data: ?[]const u8 = null;
    var at_ptr_dest = false;
    var string = string_in;

    // numbers and enumerators: the text cast to the type
    if (type_kind.isBasic() or type_kind == .@"enum") {
        const value = try castTo(c, a, type_key, string) orelse return false;
        const size: usize = @intCast(@min(@sizeOf(core.Value), keys.byteSizeFromKey(c, type_key)));
        data = try a.dupe(u8, std.mem.asBytes(&value)[0..size]);
    }

    // text into an array of characters, or behind a pointer when quoted
    const quoted = string.len >= 1 and string[0] == '"';
    if (quoted) string = string[1..];
    if (data == null and ((quoted and type_kind == .ptr) or type_kind == .array) and isTextUnit(direct_kind)) {
        if (string.len >= 1 and string[string.len - 1] == '"') string = string[0 .. string.len - 1];
        const raw = if (quoted) try eval.strings.rawFromEscaped(a, string) else string;
        // with its terminating zero
        const text = try a.alloc(u8, raw.len + 1);
        @memcpy(text[0..raw.len], raw);
        text[raw.len] = 0;
        if (type_kind == .ptr) at_ptr_dest = true;
        data = switch (direct_kind) {
            .s16, .u16, .char16, .uchar16 => std.mem.sliceAsBytes(std.unicode.utf8ToUtf16LeAlloc(a, text) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return false,
            }),
            .s32, .u32, .char32, .uchar32 => std.mem.sliceAsBytes(utf32(a, text) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return false,
            }),
            else => text,
        };
        // never past the end of an array
        if (type_kind == .array) if (data) |d| {
            data = d[0..@intCast(@min(d.len, keys.byteSizeFromKey(c, type_key)))];
        };
    }

    // a pointer: the text as an address
    if (data == null and type_kind == .ptr) {
        if (try addressFrom(c, string)) |src| {
            const size = @max(keys.byteSizeFromKey(c, src.irtree.type_key), keys.byteSizeFromKey(c, type_key));
            data = try a.dupe(u8, std.mem.asBytes(&src.value)[0..@intCast(@min(size, @sizeOf(core.Value)))]);
        }
    }

    const d = data orelse return false;
    var dst_offset = dst.value.int;
    if (at_ptr_dest) dst_offset = (try bundles.valueEvalFromEval(c, dst)).value.int;
    return c.spaceWrite(dst.space, d, .{ .min = dst_offset, .max = dst_offset +| d.len });
}

/// The value of `string` as the number or enumerator `type_key`; null where
/// it does not evaluate.
pub fn castTo(c: *eval.Ctx, a: Allocator, type_key: core.TypeKey, string: []const u8) core.Error!?core.Value {
    const ts = try eval.types.string.fromKey(c, a, type_key);
    const src = try bundles.valueEvalFromEval(c, try bundles.evalFromPrint(c, "({s})({s})", .{ ts, string }));
    return if (src.msgs.max_kind == .null) src.value else null;
}

/// `string` as an address: what it is where it is a pointer or an integer.
pub fn addressFrom(c: *eval.Ctx, string: []const u8) core.Error!?core.Eval {
    const src = try bundles.valueEvalFromEval(c, try bundles.evalFromString(c, string));
    const kind = keys.kindFromKey(src.irtree.type_key);
    if (!kinds.isPointerOrRef(kind) and !kinds.isInteger(kind)) return null;
    return if (src.irtree.mode == .value and src.msgs.max_kind == .null) src else null;
}

/// UTF-8 as UTF-32 code points.
fn utf32(a: Allocator, s: []const u8) (Allocator.Error || error{InvalidUtf8})![]u32 {
    var out: std.ArrayList(u32) = .empty;
    var it = (std.unicode.Utf8View.init(s) catch return error.InvalidUtf8).iterator();
    while (it.nextCodepoint()) |cp| try out.append(a, cp);
    return out.items;
}
