//! Tests: the debugger's dark theme, made linear.

const std = @import("std");
const dark_theme = @import("../dark_theme.zig");

const testing = std.testing;

test "dark_theme: colors are linear by their tags, alpha as written" {
    const ps = dark_theme.theme.patterns;
    try testing.expectEqualStrings("background", ps[0].tags[0]);
    // 0x1f is 31/255 in sRGB, about 0.0137 in linear light
    try testing.expectApproxEqAbs(@as(f32, 0.0137), ps[0].linear.r, 1e-3);
    try testing.expectEqual(@as(f32, 1), ps[0].linear.a);
    const shadow = for (ps) |p| {
        if (p.tags.len == 1 and std.mem.eql(u8, p.tags[0], "drop_shadow")) break p;
    } else return error.TestUnexpectedResult;
    try testing.expectEqual(@as(f32, 0), shadow.linear.r);
    try testing.expectApproxEqAbs(@as(f32, 127.0 / 255.0), shadow.linear.a, 1e-6);
}
