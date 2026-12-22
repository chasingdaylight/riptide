//! Tests: a user's theme read from and written to config text, built, and
//! chosen by commands.

const std = @import("std");
const commands = @import("../commands.zig");
const core = @import("../../core/__root__.zig");
const presets = @import("../presets.zig");
const Settings = @import("../Settings.zig");

const testing = std.testing;

test "themes: no settings is the default preset" {
    var s: Settings = .init(testing.allocator);
    defer s.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const t = try s.build(arena.allocator(), null);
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
    const t = try s.build(arena.allocator(), null);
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

test "themes: a name that is no preset's is a theme file's, after the user's colors" {
    var s = try Settings.read(testing.allocator, "theme: Mine\ntheme_color: { tags: text, value: 0xff }\n");
    defer s.deinit();
    try testing.expect(s.namesFile());
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // without the file, the user's colors alone
    try testing.expectEqual(@as(usize, 1), (try s.build(arena.allocator(), null)).patterns.len);
    const file = "theme_color: { tags: background, value: 0x102030ff }\ntheme_color: { tags: border, value: 0x405060ff }\n";
    const t = try s.build(arena.allocator(), file);
    try testing.expectEqual(@as(usize, 3), t.patterns.len);
    try testing.expectEqualStrings("background", t.patterns[1].tags[0]);
}

test "themes: a color added, set, removed; a theme forked and saved" {
    var s: Settings = .init(testing.allocator);
    defer s.deinit();
    // a color added with no theme names the default preset
    try s.addNewColor(null);
    try testing.expectEqualStrings(presets.default.display_name, s.theme);
    try testing.expectEqualStrings("", s.colors.items[0].tags);
    try testing.expectEqualStrings("0xffffffff", s.colors.items[0].value);
    try s.setColor(0, "tab background", "0x123456ff");
    try testing.expectEqualStrings("tab background", s.colors.items[0].tags);
    s.removeColor(0);
    try testing.expectEqual(@as(usize, 0), s.colors.items.len);

    // forked: the preset's colors become the user's, and no theme is named
    try s.setTheme("VS (Light)");
    try s.addColor("text", "0xff");
    try s.fork(null);
    try testing.expectEqualStrings("", s.theme);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var preset = try Settings.read(testing.allocator, "theme: \"VS (Light)\"\n");
    defer preset.deinit();
    const want = try preset.build(arena.allocator(), null);
    try testing.expectEqual(want.patterns.len, s.colors.items.len);
    const got = try s.build(arena.allocator(), null);
    for (want.patterns, got.patterns) |a, b| try testing.expectEqual(a.linear, b.linear);

    // a theme file of the colors reads back as them
    const text = try s.colorsText(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.startsWith(u8, text, "theme_color"));
    try s.setSaved("Mine");
    try testing.expectEqualStrings("Mine", s.theme);
    try testing.expectEqual(@as(usize, 0), s.colors.items.len);
    const from_file = try s.build(arena.allocator(), text);
    for (want.patterns, from_file.patterns) |a, b| try testing.expectEqual(a.linear, b.linear);
}

test "themes: a preset's command names it the theme, and the editing commands" {
    var s: Settings = .init(testing.allocator);
    defer s.deinit();
    try testing.expectEqual(commands.Outcome.edit, try commands.run(&s, .{ .name = commands.edit_user_theme }, null));
    try testing.expectEqual(commands.Outcome.set, try commands.run(&s, .{ .name = "set_theme_default_light" }, null));
    try testing.expectEqualStrings("Default (Light)", s.theme);
    try testing.expectEqual(commands.Outcome.not_theme, try commands.run(&s, .{ .name = "set_theme_nothing" }, null));
    try testing.expectEqual(commands.Outcome.not_theme, try commands.run(&s, .{ .name = "open" }, null));
    try testing.expectEqual(commands.Outcome.set, try commands.run(&s, .{ .name = commands.set_theme, .regs = .{ .string = "Mine" } }, null));
    try testing.expectEqualStrings("Mine", s.theme);
    try testing.expectEqual(commands.Outcome.set, try commands.run(&s, .{ .name = commands.add_theme_color }, null));
    try testing.expectEqual(@as(usize, 1), s.colors.items.len);
    const saved = try commands.run(&s, .{ .name = commands.save_and_set_theme, .regs = .{ .string = "Other" } }, null);
    try testing.expectEqualStrings("Other", saved.save.name);
    try testing.expect(saved.save.and_set);
    var presets_listed: usize = 0;
    for (commands.specs) |spec| {
        if (spec.hasFilterTag(commands.themes)) presets_listed += 1;
    }
    try testing.expectEqual(presets.table.len, presets_listed);
}

test "themes: a window takes the project's colors first, and its theme unless the user says not" {
    var user = try Settings.read(testing.allocator,
        \\theme: "Default (Light)"
        \\theme_color: { tags: text, value: 0xff }
        \\
    );
    defer user.deinit();
    var project = try Settings.read(testing.allocator,
        \\theme: "VS (Dark)"
        \\theme_color: { tags: border, value: 0xff00ff }
        \\
    );
    defer project.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqual(&project, Settings.chosen(&user, &project));
    const t = try Settings.buildWindow(a, &user, &project, null);
    try testing.expectEqualStrings("border", t.patterns[0].tags[0]);
    try testing.expectEqualStrings("text", t.patterns[1].tags[0]);

    // off, kept in the user's settings: the user's theme, still after both colors
    user.use_project_theme = false;
    try testing.expectEqual(&user, Settings.chosen(&user, &project));
    const text = try user.write(testing.allocator);
    defer testing.allocator.free(text);
    var back = try Settings.read(testing.allocator, text);
    defer back.deinit();
    try testing.expectEqual(@as(?bool, false), back.use_project_theme);
    const off = try Settings.buildWindow(a, &user, &project, null);
    try testing.expect((try background(t)).r < 0.2);
    try testing.expect((try background(off)).r > 0.8);

    // a project that names no theme leaves the user's
    var bare: Settings = .init(testing.allocator);
    defer bare.deinit();
    user.use_project_theme = null;
    try testing.expectEqual(&user, Settings.chosen(&user, &bare));
}

fn background(t: core.Theme) !core.RGBAf32 {
    for (t.patterns) |p| if (p.tags.len == 1 and std.mem.eql(u8, p.tags[0], "background")) return p.linear;
    return error.TestUnexpectedResult;
}
