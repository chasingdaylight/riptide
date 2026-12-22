//! Tests: a user's theme read from and written to config text, built, and
//! chosen by commands.

const std = @import("std");
const commands = @import("../commands.zig");
const presets = @import("../presets.zig");
const Lister = @import("../../commands/Lister.zig");
const Settings = @import("../Settings.zig");

const testing = std.testing;

test "themes: no settings is the default preset" {
    var s: Settings = .init(testing.allocator);
    defer s.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const t = try s.build(arena.allocator());
    try testing.expectEqual(@as(usize, 69), t.patterns.len);
    const empty = try s.write(testing.allocator);
    defer testing.allocator.free(empty);
    try testing.expectEqualStrings("", empty);
}

test "themes: the user's colors come first, and read back as written" {
    const text =
        \\window: { panels: {} }
        \\theme: "Default (Light)"
        \\theme_color: { tags: "tab background", value: 0xff0000ff }
        \\theme_color: { tags: text, value: 0xff }
        \\
    ;
    var s = try Settings.read(testing.allocator, text);
    defer s.deinit();
    try testing.expectEqualStrings("Default (Light)", s.theme);
    try testing.expectEqual(@as(usize, 2), s.colors.items.len);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const t = try s.build(arena.allocator());
    try testing.expectEqual(@as(usize, 2 + 70), t.patterns.len);
    try testing.expectEqualStrings("tab", t.patterns[0].tags[0]);
    try testing.expectEqual(@as(f32, 1), t.patterns[0].linear.r);
    try testing.expectEqualStrings("text", t.patterns[1].tags[0]);
    // the preset's own after them
    try testing.expectEqualStrings("background", t.patterns[2].tags[0]);

    const written = try s.write(testing.allocator);
    defer testing.allocator.free(written);
    var again = try Settings.read(testing.allocator, written);
    defer again.deinit();
    try testing.expectEqualStrings(s.theme, again.theme);
    for (s.colors.items, again.colors.items) |a, b| {
        try testing.expectEqualStrings(a.tags, b.tags);
        try testing.expectEqualStrings(a.value, b.value);
    }
}

test "themes: a name that is no preset's leaves the user's colors alone" {
    var s = try Settings.read(testing.allocator, "theme: Mine\ntheme_color: { tags: text, value: 0xff }\n");
    defer s.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(@as(usize, 1), (try s.build(arena.allocator())).patterns.len);
}

test "themes: a preset's command names it the theme, and edit_user_theme lists them" {
    var s: Settings = .init(testing.allocator);
    defer s.deinit();
    var lister: Lister = .{};
    try testing.expectEqual(commands.Outcome.listed, try commands.run(&s, &lister, .{ .name = commands.edit_user_theme }));
    try testing.expect(lister.open);
    try testing.expectEqualStrings(commands.themes, lister.filter_tag);
    try testing.expectEqual(commands.Outcome.set, try commands.run(&s, &lister, .{ .name = "set_theme_default_light" }));
    try testing.expectEqualStrings("Default (Light)", s.theme);
    try testing.expectEqual(commands.Outcome.not_theme, try commands.run(&s, &lister, .{ .name = "set_theme_nothing" }));
    try testing.expectEqual(commands.Outcome.not_theme, try commands.run(&s, &lister, .{ .name = "open" }));
    try testing.expectEqual(presets.table.len + 1, commands.specs.len);
    for (commands.specs[1..]) |spec| try testing.expect(spec.hasFilterTag(commands.themes));
}
