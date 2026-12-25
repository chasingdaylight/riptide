//! Theme patterns from `theme_color`s: each a `tags` of tags separated by
//! spaces and a `value` of sRGB with red in the high byte, made linear.
//!
//! After "apply theme tasks" of `rd_window_frame` (`src/raddbg/
//! raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger; MIT,
//! Copyright (c) Epic Games Tools.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const rgl = @import("rstd").rgl;
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const ThemePattern = core.ThemePattern;

const srgb = rgl.color.SrgbStd.gamma_law;

/// The pattern of a color's `tags` and `value`. A value that does not read
/// as a number is 0, as the reference's evaluation of it gives.
pub fn of(arena: Allocator, tags: []const u8, value: []const u8) Allocator.Error!ThemePattern {
    var list: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeScalar(u8, tags, ' ');
    while (it.next()) |t| try list.append(arena, t);
    const rgba = std.fmt.parseInt(u32, value, 0) catch 0;
    return .{ .tags = list.items, .linear = linear(rgba) };
}

/// Appends the pattern of each `theme_color` in `root`'s tree, in a
/// depth-first walk, to `out`; its strings are the tree's.
pub fn appendTree(arena: Allocator, out: *std.ArrayList(ThemePattern), root: *Node) Allocator.Error!void {
    var it: ?*Node = root;
    while (it) |n| : (it = n.recDepthFirstPre(root).next) {
        if (!std.mem.eql(u8, n.string, "theme_color")) continue;
        try out.append(arena, try of(arena, firstString(n, "tags"), firstString(n, "value")));
    }
}

/// The string of the first child of `n`'s child `name`; empty without one.
fn firstString(n: *const Node, name: []const u8) []const u8 {
    const c = n.childFromString(name) orelse return "";
    const v = c.first orelse return "";
    return v.string;
}

/// `rgba` (red in the high byte) in linear light, alpha as it is.
pub fn linear(rgba: u32) core.RGBAf32 {
    const c = struct {
        fn channel(v: u32, shift: u5) f32 {
            return @as(f32, @floatFromInt((v >> shift) & 0xff)) / 255;
        }
    }.channel;
    return .{
        .r = rgl.color.gammaDecodeChannel(srgb, c(rgba, 24)),
        .g = rgl.color.gammaDecodeChannel(srgb, c(rgba, 16)),
        .b = rgl.color.gammaDecodeChannel(srgb, c(rgba, 8)),
        .a = c(rgba, 0),
    };
}
