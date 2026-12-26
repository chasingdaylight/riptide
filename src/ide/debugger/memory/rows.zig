//! The Memory view's rows: each row's address, its bytes in cells of two
//! hexadecimal digits, darker toward zero, `x` where a byte cannot be
//! read, the selection outlined, marks at the bytes where annotations
//! begin, and the row's bytes as ASCII text with the selection behind it.
//! Ported from "build rows" and "produce fancy strings for all possible
//! byte values in all cells" of `RD_VIEW_UI_FUNCTION_DEF(memory)`
//! (`src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const annotations = @import("annotations.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;
const core = ui.core;
const flag = core.box_flag;
const RGBAf32 = core.RGBAf32;

/// Each byte's two digits.
const hex_digits: [256][2]u8 = blk: {
    var t: [256][2]u8 = undefined;
    const d = "0123456789abcdef";
    for (&t, 0..) |*e, i| e.* = .{ d[i >> 4], d[i & 15] };
    break :blk t;
};

/// What a cell shows of `byte`: its digits, or `x` where it cannot be read.
pub fn cellText(byte: u8, bad: bool) []const u8 {
    if (bad) return "x";
    return &hex_digits[byte];
}

/// A row's address, as the reference writes it, in `digits` digits.
pub fn addressText(a: Allocator, vaddr: u64, digits: u8) Allocator.Error![]const u8 {
    return a.print("0x{x:0>[1]}", .{ vaddr, digits });
}

/// `bytes` as ASCII, a dot for each control, space or byte past 127.
pub fn asciiText(a: Allocator, bytes: []const u8) Allocator.Error![]const u8 {
    const out = try a.dupe(u8, bytes);
    for (out) |*b| if (b.* <= 32 or b.* > 127) {
        b.* = '.';
    };
    return out;
}

/// Bit `i` of `flags`.
pub fn bit(flags: []const u64, i: usize) bool {
    return flags[i / 64] & (@as(u64, 1) << @intCast(i % 64)) != 0;
}

/// The sides of the selection's outline a byte's cell draws.
pub fn outline(sel_last: Range, view_min: u64, num_columns: u64, row: u64, vaddr: u64) core.BoxFlags {
    const in = sel_last.min <= vaddr and vaddr <= sel_last.max;
    var f: core.BoxFlags = 0;
    if (sel_last.min == vaddr) f |= flag.draw_side_left;
    if (sel_last.max == vaddr) f |= flag.draw_side_right;
    if (in and row == (sel_last.min - view_min) / num_columns) f |= flag.draw_side_top;
    if (in and row == (sel_last.max - view_min) / num_columns) f |= flag.draw_side_bottom;
    return f;
}

/// `a` darkened toward black by `t`, as `mix_4f32` with black.
fn darken(c: RGBAf32, t: f32) RGBAf32 {
    return .{ .r = c.r * (1 - t), .g = c.g * (1 - t), .b = c.b * (1 - t), .a = c.a * (1 - t) + t };
}

/// An annotation's background, mixed with the view's as the reference
/// mixes it by how far its brightness is from the text's.
pub fn background(s: *core.State, an: *const annotations.Annotation) Allocator.Error!?RGBAf32 {
    const shade = an.shade orelse return null;
    const n: f32 = @floatFromInt(shade);
    const t = if (an.faint) 0.05 * n else 0.2 * (n + 1);
    const c = darken(try s.colorFromName(if (an.faint) "background" else an.color), t);
    const bg = try s.colorFromName("background");
    const tx = try s.colorFromName("text");
    const mix = std.math.clamp(1 - @abs(brightness(c) - brightness(tx)) * 0.5, 0, 1);
    return .{
        .r = c.r + (bg.r - c.r) * mix,
        .g = c.g + (bg.g - c.g) * mix,
        .b = c.b + (bg.b - c.b) * mix,
        .a = c.a + (bg.a - c.a) * mix,
    };
}

/// The value of HSV: the largest component.
fn brightness(c: RGBAf32) f32 {
    return @max(c.r, @max(c.g, c.b));
}

/// A byte's digits' color: from the weak text's at zero to the neutral
/// text's at 255, zero at half opacity.
pub fn byteColor(weak: RGBAf32, full: RGBAf32, byte: u8) RGBAf32 {
    const t = @as(f32, @floatFromInt(byte)) / 255;
    var c: RGBAf32 = .{
        .r = weak.r + (full.r - weak.r) * t,
        .g = weak.g + (full.g - weak.g) * t,
        .b = weak.b + (full.b - weak.b) * t,
        .a = weak.a + (full.a - weak.a) * t,
    };
    if (byte == 0) c.a *= 0.5;
    return c;
}
