//! Tests: the terminal's sixteen colors, the theme's where it sets them,
//! else Material Dark or Light by the background's lightness.

const std = @import("std");
const core = @import("../../../ui/core/__root__.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const patterns = @import("../../../ui/themes/patterns.zig");
const palette = @import("../palette.zig");
const RowDraw = @import("../RowDraw.zig");

const testing = std.testing;

fn colorsOf(theme: []const core.ThemePattern) !RowDraw.Colors {
    var h = harness.Harness.init(null);
    defer h.deinit();
    h.theme = .{ .patterns = theme };
    const s = try h.begin();
    const colors = try RowDraw.Colors.of(s);
    try h.end();
    return colors;
}

fn expectColor(rgb: u24, c: core.RGBAf32) !void {
    try testing.expect(patterns.linear(@as(u32, rgb) << 8 | 0xff).equals(c));
}

test "ide terminal palette: Material Dark on a dark background, Light on a light one" {
    const tags_bg: []const []const u8 = &.{"background"};
    const dark = try colorsOf(&.{.{ .tags = tags_bg, .linear = patterns.linear(0x1f1f1fff) }});
    try expectColor(0xb7141f, dark.basic[1]);
    try expectColor(0x701aa2, dark.basic[5]);
    try expectColor(0xd9d9d9, dark.basic[15]);
    const light = try colorsOf(&.{.{ .tags = tags_bg, .linear = patterns.linear(0xf0f0f0ff) }});
    try expectColor(0x560088, light.basic[5]);
    try expectColor(0xbfaa00, light.basic[11]);
}

test "ide terminal palette: the theme's own color wins, bold brightens the first eight" {
    const tags_bg: []const []const u8 = &.{"background"};
    const tags_red: []const []const u8 = &.{"terminal_red"};
    const colors = try colorsOf(&.{
        .{ .tags = tags_bg, .linear = patterns.linear(0x1f1f1fff) },
        .{ .tags = tags_red, .linear = patterns.linear(0x123456ff) },
    });
    try expectColor(0x123456, colors.basic[1]);
    try expectColor(0x0e717c, colors.basic[6]);
    const bold = colors.pair(.{ .fg = .{ .index = 2 }, .bold = true });
    try expectColor(0x7aba3a, bold[0]);
    // past the sixteen, xterm's palette
    const cube = colors.pair(.{ .fg = .{ .index = 196 } });
    try expectColor(0xff0000, cube[0]);
}

test "ide terminal palette: names and defaults line up" {
    try testing.expectEqual(@as(usize, 16), palette.names.len);
    try testing.expect(palette.defaults(0, 0, 0) == &palette.material_dark);
    try testing.expect(palette.defaults(1, 1, 1) == &palette.material_light);
}
