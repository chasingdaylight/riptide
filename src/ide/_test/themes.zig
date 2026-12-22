//! Tests: the theme and fonts of `riptide ui`: a preset chosen in the
//! palette applies at once, and the user file keeps them.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const font_settings = @import("../font_settings.zig");
const frame_test = @import("frame.zig");
const Frame = @import("../Frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

fn background(t: core.Theme) !core.RGBAf32 {
    for (t.patterns) |p| if (p.tags.len == 1 and std.mem.eql(u8, p.tags[0], "background")) return p.linear;
    return error.TestUnexpectedResult;
}

test "ide themes: Edit User Theme lists the presets, and one chosen applies at once" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    for (0..3) |_| try f.step();
    try testing.expect((try background(f.frame.theme)).r < 0.1);
    try f.key(.p, m.ctrl | m.shift);
    try f.typeText("edit user theme");
    try f.key(.@"return", 0);
    for (0..2) |_| try f.step();
    try testing.expect(f.frame.lister.open);
    try testing.expectEqualStrings("themes", f.frame.lister.filter_tag);
    _ = try f.center("###row_set_theme_default_dark");
    try testing.expect(f.center("###row_exit") catch null == null);
    try f.typeText("light");
    try f.key(.@"return", 0);
    try testing.expect(!f.frame.lister.open);
    try testing.expectEqualStrings("Default (Light)", f.frame.theme_settings.theme);
    try testing.expect((try background(f.frame.theme)).r > 0.8);
    try testing.expect((try background(f.h.theme)).r > 0.8);
}

test "ide themes: the user file keeps the theme, the user's colors and the fonts" {
    const user =
        \\theme: "VS (Light)"
        \\theme_color: { tags: "tab background", value: 0x123456ff }
        \\main_font: "C:\\Fonts\\a.ttf"
        \\use_alternative_font_for_ui: 0
        \\font: "C:\\Fonts\\b.ttf"
        \\
    ;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.deinit();
    try f.frame.init(testing.allocator, f.frame.fonts, user);
    try testing.expectEqualStrings("VS (Light)", f.frame.theme_settings.theme);
    try testing.expectEqualStrings("tab", f.frame.theme.patterns[0].tags[0]);
    const text = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(text);
    var back: Frame = undefined;
    try back.init(testing.allocator, f.frame.fonts, text);
    defer back.deinit();
    try testing.expectEqualStrings("VS (Light)", back.theme_settings.theme);
    try testing.expectEqual(@as(usize, 1), back.theme_settings.colors.items.len);
    try testing.expectEqualStrings("0x123456ff", back.theme_settings.colors.items[0].value);
    const paths = back.font_settings.paths();
    try testing.expectEqualStrings("C:\\Fonts\\b.ttf", paths.main orelse return error.TestUnexpectedResult);
    try testing.expectEqualStrings("C:\\Fonts\\b.ttf", paths.code orelse return error.TestUnexpectedResult);
    try testing.expectEqualStrings("C:\\Fonts\\a.ttf", back.font_settings.main_font);
}

test "ide themes: main_font and code_font name the two fonts; none, the defaults" {
    var s = try font_settings.read(testing.allocator, "code_font: \"D:\\\\c.ttf\"\n");
    defer s.deinit();
    try testing.expect(s.paths().main == null);
    try testing.expectEqualStrings("D:\\c.ttf", s.paths().code orelse return error.TestUnexpectedResult);
    const empty: font_settings.Settings = .{ .gpa = testing.allocator };
    const none = try empty.write(testing.allocator);
    defer testing.allocator.free(none);
    try testing.expectEqualStrings("", none);
}
