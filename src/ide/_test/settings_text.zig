//! Tests: each spelling of on and off, for the settings that take one, in
//! the user's file, the project's and a tab's (#613).

const std = @import("std");
const analysis = @import("../../project/__root__.zig").analysis;
const disasm_settings = @import("../debugger/disasm/settings.zig");
const font_settings = @import("../font_settings.zig");
const frame_test = @import("frame.zig");
const git_blame = @import("../git_blame.zig");
const memory_settings = @import("../debugger/memory/settings.zig");
const Settings = @import("../../project/__root__.zig").Settings;
const settings_text = @import("../settings_text.zig");
const symbol_settings = @import("../symbol_settings.zig");
const text_settings = @import("../text_settings.zig");
const whitespace = @import("../whitespace.zig");

const testing = std.testing;

const Case = struct { text: []const u8, on: bool };
const cases = [_]Case{
    .{ .text = "1", .on = true },
    .{ .text = "true", .on = true },
    .{ .text = "0", .on = false },
    .{ .text = "false", .on = false },
};

test "ide settings text: a flag's spellings" {
    for (cases) |c| try testing.expectEqual(c.on, settings_text.flag(c.text));
    try testing.expectEqual(true, settings_text.flag(" True "));
    try testing.expectEqual(false, settings_text.flag("FALSE\t"));
    for ([_][]const u8{ "", "2", "maybe" }) |v| try testing.expectEqual(null, settings_text.flag(v));
}

test "ide settings text: the user's file" {
    for (cases) |c| {
        const text = try testing.allocator.print("auto_download_debug_info: {0s}\nuse_alternative_font_for_ui: {0s}\n", .{c.text});
        defer testing.allocator.free(text);
        var s = try symbol_settings.Owned.read(testing.allocator, text);
        defer s.deinit();
        try testing.expectEqual(c.on, s.value.download);
        var fonts = try font_settings.read(testing.allocator, text);
        defer fonts.deinit();
        try testing.expectEqual(c.on, fonts.use_alternative_font_for_ui);
    }
    // not known: the default
    var s = try symbol_settings.Owned.read(testing.allocator, "auto_download_debug_info: maybe\n");
    defer s.deinit();
    try testing.expect(s.value.download);
}

test "ide settings text: the project's file" {
    for (cases) |c| {
        const text = try testing.allocator.print(
            \\trim_trailing_whitespace: {0s}
            \\format_on_save: {0s}
            \\ast_check: {0s}
            \\check_build: {0s}
            \\clang_tidy: {0s}
            \\clang_analyzer: {0s}
            \\target: {{ executable: "a.exe", enabled: {0s} }}
            \\breakpoint: {{ source_location: "a.c:1:1", enabled: {0s} }}
            \\
        , .{c.text});
        defer testing.allocator.free(text);
        var s = try Settings.read(testing.allocator, text);
        defer s.deinit();
        try testing.expectEqual(c.on, s.trim_trailing_whitespace);
        try testing.expectEqual(c.on, s.format_on_save);
        for (std.enums.values(analysis.Check)) |check| try testing.expectEqual(c.on, s.analysis.contains(check));
        try testing.expectEqual(c.on, s.debugging.targets.items[0].enabled);
        try testing.expectEqual(c.on, s.debugging.breakpoints.items[0].enabled);
    }
}

test "ide settings text: a tab's" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.openSamples();
    const tree = f.frame.tree;
    const t = tree.focused.tabs.items[0];
    for (cases) |c| {
        for ([_][]const u8{ text_settings.line_numbers_setting, text_settings.unusual_setting, text_settings.wrap_setting, whitespace.trim_setting, git_blame.setting, "show_code_bytes", "auto_columns" }) |name| try tree.setTabSetting(t, name, c.text);
        try testing.expectEqual(c.on, text_settings.lineNumbers(t));
        try testing.expectEqual(c.on, text_settings.markUnusual(t));
        try testing.expectEqual(c.on, text_settings.lineWrapping(t));
        try testing.expectEqual(c.on, try whitespace.trims(&f.frame, t));
        try testing.expectEqual(c.on, git_blame.shown(t));
        try testing.expectEqual(c.on, disasm_settings.of(t).show_code_bytes);
        try testing.expectEqual(c.on, memory_settings.of(t).auto_columns);
    }
}
