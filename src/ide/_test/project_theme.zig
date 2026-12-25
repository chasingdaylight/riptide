//! Tests: the project's theme in `riptide ui`: taken from the project's
//! settings file when it is opened, left for the user's when the window's
//! `use_project_theme` is off, and edited in the Project Theme view, which
//! writes the file.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const user_settings_view = @import("../user_settings_view.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn background(t: core.Theme) !core.RGBAf32 {
    for (t.patterns) |p| if (p.tags.len == 1 and std.mem.eql(u8, p.tags[0], "background")) return p.linear;
    return error.TestUnexpectedResult;
}

test "ide project theme: the project's theme and colors, its view, and the user's switch" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "default.riptide_project", .data =
        \\theme: "Default (Light)"
        \\theme_color: { tags: border, value: 0xff0000ff }
        \\
    });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    f.frame.io = io;
    try testing.expect((try background(f.frame.theme)).r < 0.1);
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    try testing.expect((try background(f.frame.theme)).r > 0.8);
    try testing.expectEqualStrings("border", f.frame.theme.patterns[0].tags[0]);

    // the user's switch: off, the user's theme with the project's colors still first
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..2) |_| try f.step();
    try f.click(.left, "###use_project_theme");
    try testing.expectEqual(@as(?bool, false), f.frame.theme_settings.use_project_theme);
    try testing.expect((try background(f.frame.theme)).r < 0.1);
    try testing.expectEqualStrings("border", f.frame.theme.patterns[0].tags[0]);
    f.frame.theme_settings.use_project_theme = null;
    try f.frame.applyTheme();

    // its view: a color added there is the project's, and written to its file
    try f.frame.queue.push("edit_project_theme", .{});
    for (0..2) |_| try f.step();
    const shown = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(user_settings_view.project_name, shown.view);
    _ = try f.center("###color_value_0");
    try f.click(.left, "###add_theme_color");
    const project = &(f.frame.projects.current orelse return error.TestUnexpectedResult);
    try testing.expectEqual(@as(usize, 2), project.settings.theme.colors.items.len);
    try testing.expectEqual(@as(usize, 0), f.frame.theme_settings.colors.items.len);
    const text = try tmp.dir.readFileAlloc(io, "default.riptide_project", a, .limited(1 << 20));
    try testing.expect(std.mem.find(u8, text, "theme: \"Default (Light)\"") != null);
    try testing.expect(std.mem.find(u8, text, "0xffffffff") != null);
    try testing.expect(std.mem.find(u8, text, "form_language") != null);

    // a preset chosen with the view focused is the project's
    try f.frame.queue.push("set_theme_vs_dark", .{});
    try f.step();
    try testing.expectEqualStrings("VS (Dark)", project.settings.theme.theme);
    try testing.expectEqualStrings("", f.frame.theme_settings.theme);
    try testing.expect((try background(f.frame.theme)).r < 0.2);
}
