//! Tests: the theme and fonts of `riptide ui`: the User Settings view, a
//! preset chosen applies at once, theme files and theme packages, fonts
//! opened as they are set, and the user file keeps them.

const std = @import("std");
const carried = @import("carried_fonts");
const font = @import("rstd").rgl.font.cache;
const core = @import("../../ui/core/__root__.zig");
const fake_files = @import("../../packages/_test/fake_files.zig");
const font_settings = @import("../font_settings.zig");
const frame_test = @import("frame.zig");
const Frame = @import("../Frame.zig");
const panels = @import("../../ui/panels/__root__.zig");
const user_settings_view = @import("../user_settings_view.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

fn background(t: core.Theme) !core.RGBAf32 {
    for (t.patterns) |p| if (p.tags.len == 1 and std.mem.eql(u8, p.tags[0], "background")) return p.linear;
    return error.TestUnexpectedResult;
}

test "ide themes: Edit User Theme shows the settings, whose theme lists the presets" {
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
    const shown = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(user_settings_view.name, shown.view);
    // a second time focuses the same tab
    try f.frame.queue.push("edit_user_theme", .{});
    try f.step();
    var tabs: usize = 0;
    var it: ?*panels.Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, user_settings_view.name)) tabs += 1;
    };
    try testing.expectEqual(@as(usize, 1), tabs);

    try f.click(.left, "###user_theme");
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

test "ide themes: colors added, forked and saved as a theme file, which is listed and set" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 1300 };
    f.frame.io = io;
    f.frame.user_path = try a.print(".zig-cache/tmp/{s}/default.riptide_user", .{tmp.sub_path});
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..3) |_| try f.step();

    // a color added by its button, then set in its row
    try f.click(.left, "###add_theme_color");
    try testing.expectEqual(@as(usize, 1), f.frame.theme_settings.colors.items.len);
    try testing.expectEqualStrings("Default (Dark)", f.frame.theme_settings.theme);
    try f.frame.theme_settings.setColor(0, "background", "0xff0000ff");
    try f.frame.applyTheme();
    try testing.expect((try background(f.frame.theme)).r > 0.9);
    try f.step();
    _ = try f.center("###color_value_0");

    // forked: every color of the preset, and no theme named
    try f.frame.queue.push("fork_theme", .{});
    try f.step();
    try testing.expectEqualStrings("", f.frame.theme_settings.theme);
    try testing.expect(f.frame.theme_settings.colors.items.len > 60);
    try f.frame.theme_settings.setColor(0, "background", "0x00ff00ff");

    // saved and set: the file holds the colors, which are the theme's now
    try f.frame.queue.push("save_and_set_theme", .{ .string = "Mine" });
    try f.step();
    const text = try tmp.dir.readFileAlloc(io, "themes/Mine", a, .limited(1 << 20));
    try testing.expect(std.mem.startsWith(u8, text, "theme_color"));
    try testing.expectEqualStrings("Mine", f.frame.theme_settings.theme);
    try testing.expectEqual(@as(usize, 0), f.frame.theme_settings.colors.items.len);
    try testing.expect((try background(f.frame.theme)).g > 0.9);

    // the file is listed after the presets, and chosen there
    try f.frame.queue.push("set_theme_default_light", .{});
    try f.step();
    try testing.expectEqualStrings("Default (Light)", f.frame.theme_settings.theme);
    f.frame.lister.openWith("themes", false, .zero);
    try f.step();
    try f.typeText("mine");
    try f.key(.@"return", 0);
    try testing.expectEqualStrings("Mine", f.frame.theme_settings.theme);
    try testing.expect((try background(f.frame.theme)).g > 0.9);

    // a bad name is not saved
    try f.frame.queue.push("save_theme", .{ .string = "a/b" });
    try f.step();
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Not saved"));
}

test "ide themes: an installed theme package is listed by its title and set" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.createDirPath(io, "local/packages/dusk/1.0.0");
    try tmp.dir.writeFile(io, .{ .sub_path = "local/packages/dusk/1.0.0/package.riptide_package", .data = fake_files.theme });
    try tmp.dir.writeFile(io, .{ .sub_path = "local/packages/dusk/1.0.0/dusk.riptide_theme", .data = "theme_color: {tags: background, value: 0x0000ffff}\n" });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.user_path = try a.print("{s}/default.riptide_user", .{base});
    f.frame.packages.local = try a.print("{s}/local", .{base});
    for (0..3) |_| try f.step();
    try testing.expectEqual(@as(usize, 1), f.frame.packages.installed.len);

    f.frame.lister.openWith("themes", false, .zero);
    try f.step();
    try f.typeText("dusk");
    try f.key(.@"return", 0);
    try testing.expectEqualStrings("Dusk", f.frame.theme_settings.theme);
    try testing.expect((try background(f.frame.theme)).b > 0.9);
}

test "ide themes: fonts named in the settings view open at the next frame" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    const consolas = f.cache.tagFromPath(testing.io, "consola.ttf") catch return error.SkipZigTest;
    try f.frame.font_settings.set(&f.frame.font_settings.main_font, "consola.ttf");
    f.frame.fonts_changed = true;
    try f.step();
    try testing.expectEqual(consolas, f.frame.fonts.main);
    try testing.expectEqual(try f.cache.tagFromData(carried.code), f.frame.fonts.code);
    try f.frame.font_settings.set(&f.frame.font_settings.code_font, "No Such Font Family");
    f.frame.fonts_changed = true;
    try f.step();
    try testing.expectEqual(try f.cache.tagFromData(carried.code), f.frame.fonts.code);
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "The font No Such Font Family"));
}

/// Every printable character of ASCII.
const ascii = ascii: {
    var s: [95]u8 = undefined;
    for (&s, 32..) |*c, i| c.* = i;
    break :ascii s;
};

test "ide themes: with no font named the carried ones are opened, the main one with its other faces" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var cache: font.Cache = .init(testing.allocator);
    defer cache.deinit();
    var s: font_settings.Settings = .{ .gpa = testing.allocator };
    defer s.deinit();
    const own = try s.open(arena.allocator(), &cache, testing.io);
    try testing.expectEqual(try cache.tagFromData(carried.main), own.main);
    try testing.expectEqual(try cache.tagFromData(carried.code), own.code);
    try testing.expectEqual(try cache.tagFromData(carried.main_strong), own.faces.strong);
    try testing.expectEqual(try cache.tagFromData(carried.main_emphasis), own.faces.emphasis);
    try testing.expectEqual(try cache.tagFromData(carried.main_strong_emphasis), own.faces.strong_emphasis);
    try testing.expectEqual(null, own.failed);
    // what is measured is what the window draws, at each size
    for (6..25) |pt| for ([_]font.Tag{ own.main, own.code, own.faces.strong orelse own.main, own.faces.emphasis orelse own.main, own.faces.strong_emphasis orelse own.main }) |tag| {
        const size: f32 = @floatFromInt(pt);
        const drawn = try cache.runFromString(tag, size, 0, 0, .{ .smooth = true, .hinted = true }, &ascii);
        try testing.expectEqual((try cache.dimFromString(tag, size, 0, 0, &ascii)).x, drawn.dim.x);
    };
    // every letter of the code's font is as wide, its icons too
    const cell = try cache.columnSize(own.code, 11);
    for ([_][]const u8{ "i", "W", "\u{2500}", "\u{E0B0}", "\u{F015}" }) |c| try testing.expectApproxEqAbs(cell, (try cache.dimFromString(own.code, 11, 0, 0, c)).x, 0.01);
    // one that cannot be read leaves the carried ones
    try s.set(&s.main_font, "no such font.ttf");
    const kept = try s.open(arena.allocator(), &cache, testing.io);
    try testing.expectEqualStrings("no such font.ttf", kept.failed orelse return error.TestUnexpectedResult);
    try testing.expectEqual(own.main, kept.main);
    try testing.expectEqual(own.faces.strong, kept.faces.strong);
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

test "ide themes: the files of a font's other faces" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("C:\\F\\segoeuib.ttf", try font_settings.faceFile(a, "C:\\F\\segoeui.ttf", "b") orelse return error.NoFile);
    try testing.expectEqualStrings("C:\\F\\Plex-Bold.ttf", try font_settings.faceFile(a, "C:\\F\\Plex-Regular.ttf", "-Bold") orelse return error.NoFile);
    try testing.expect(try font_settings.faceFile(a, "C:\\F\\segoeui.ttf", "-Bold") == null);
    try testing.expect(try font_settings.faceFile(a, "C:\\F\\Plex-Regular.ttf", "b") == null);
    try testing.expect(try font_settings.faceFile(a, "", "b") == null);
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
