//! Notes on lines, such as the problems a compiler or a language server
//! reports: each line with notes has its number in the color of the most
//! severe, a tint of that color, and the notes' messages after its text.

const std = @import("std");
const draw = @import("rstd").rgl.drawlist;
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;

pub const Severity = enum {
    @"error",
    warning,
    note,

    /// The theme's tag whose text color shows it.
    pub fn tag(self: Severity) []const u8 {
        return switch (self) {
            .@"error" => "bad",
            .warning => "neutral",
            .note => "weak",
        };
    }
};

pub const Note = struct {
    /// 0-based.
    line: u64,
    severity: Severity,
    message: []const u8,
};

/// The text colors of the severities, from the theme on `ui`'s stacks.
pub fn colors(ui: *core.State) Allocator.Error![3]core.RGBAf32 {
    var out: [3]core.RGBAf32 = undefined;
    for (&out, 0..) |*c, i| {
        _ = try ui.pushTag(@as(Severity, @fromBackingInt(@intCast(i))).tag());
        defer _ = ui.popTag();
        c.* = try ui.colorFromName("text");
    }
    return out;
}

/// The most severe of the notes of `line`, if it has any.
pub fn worst(notes: []const Note, line: u64) ?Severity {
    var out: ?Severity = null;
    for (notes) |n| {
        if (n.line != line) continue;
        if (out == null or @backingInt(n.severity) < @backingInt(out orelse n.severity)) out = n.severity;
    }
    return out;
}

/// Appends the messages of `line`'s notes to `fs`, each in its color,
/// after a gap of four spaces.
pub fn appendMessages(arena: Allocator, fs: *draw.FStrList, params: draw.FStrParams, palette: *const [3]core.RGBAf32, notes: []const Note, line: u64) Allocator.Error!void {
    for (notes) |n| {
        if (n.line != line) continue;
        try fs.pushNew(arena, params, .{}, "    ");
        // one line of it
        const first = n.message[0 .. std.mem.findScalar(u8, n.message, '\n') orelse n.message.len];
        try fs.pushNew(arena, params, .{ .color = palette[@backingInt(n.severity)] }, first);
    }
}
