//! What an editor marks in its margin and text besides notes and folds:
//! characters outside plain ASCII, and invisible ones, tinted in their
//! colors with a dot beside their lines' numbers.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Box = core.Box;
const Bucket = rstd.rgl.drawlist.Bucket;
const State = core.State;
const fnt = rstd.rgl.font.cache;
const text = rstd.text;
const Unusual = text.unusual.Mark;

/// The colors of the kinds of unusual characters: the theme's bad text for
/// invisible characters and bytes that are not UTF-8, its neutral text for
/// the others.
pub fn unusualColors(ui: *State) Allocator.Error![3]core.RGBAf32 {
    var out: [3]core.RGBAf32 = undefined;
    for (&out, [_][]const u8{ "bad", "bad", "neutral" }) |*c, tag| {
        _ = try ui.pushTag(tag);
        defer _ = ui.popTag();
        c.* = try ui.colorFromName("text");
    }
    return out;
}

/// The kind among `marks` that comes first: invisible, then invalid.
pub fn mostUnusual(marks: []const Unusual) text.unusual.Kind {
    var out: text.unusual.Kind = .other;
    for (marks) |m| if (@backingInt(m.kind) < @backingInt(out)) {
        out = m.kind;
    };
    return out;
}

/// A dot at the right of a line number's box.
pub fn drawDot(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const color: *const core.RGBAf32 = @ptrCast(@alignCast(user_data orelse return));
    const size = @max(4, @floor((box.rect.max.y - box.rect.min.y) * 0.3));
    const x = box.rect.max.x - size - @floor(size * 0.5);
    const y = @floor((box.rect.min.y + box.rect.max.y - size) / 2);
    _ = try bucket.rect(arena, .{ .min = .{ .x = x, .y = y }, .max = .{ .x = x + size, .y = y + size } }, color.*, size / 2, 0, 1);
}
