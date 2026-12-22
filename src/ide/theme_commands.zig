//! The theme's commands in the window (`ui.themes.commands`): the theme
//! file a theme names read from the themes folder, the theme built again
//! when it changes, `edit_user_theme` showing the User Settings view, and
//! a theme saved to a file.

const std = @import("std");
const theme_files = @import("theme_files.zig");
const ui = @import("../ui/__root__.zig");
const user_settings_view = @import("user_settings_view.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const commands = ui.themes.commands;

/// Runs `c` if it is a theme's; whether it was.
pub fn run(fr: *Frame, c: ui.commands.Queue.Cmd, arena: Allocator) Allocator.Error!bool {
    switch (try commands.run(&fr.theme_settings, c, try themeFile(fr, arena))) {
        .not_theme => return false,
        .edit => try showSettings(fr),
        .set => try fr.applyTheme(),
        .save => |s| try save(fr, s.name, s.and_set, arena),
    }
    return true;
}

/// The text of the theme file the user's theme names, if it is one and
/// can be read.
pub fn themeFile(fr: *const Frame, arena: Allocator) Allocator.Error!?[]const u8 {
    if (!fr.theme_settings.namesFile()) return null;
    const io = fr.io orelse return null;
    const dir = try themesFolder(fr, arena) orelse return null;
    return theme_files.load(arena, io, dir, fr.theme_settings.theme);
}

/// The folder of the theme files, beside the user file; none without one.
pub fn themesFolder(fr: *const Frame, arena: Allocator) Allocator.Error!?[]const u8 {
    const user = fr.user_path orelse return null;
    return try theme_files.folder(arena, user);
}

/// Focuses the User Settings tab, opening one in the focused panel when
/// there is none.
fn showSettings(fr: *Frame) Allocator.Error!void {
    const tree = fr.tree;
    var it: ?*ui.panels.Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) for (p.tabs.items) |t| {
        if (!std.mem.eql(u8, t.view, user_settings_view.name)) continue;
        tree.focusTab(p, t);
        tree.focusPanel(p);
        return;
    };
    _ = try tree.openTab(tree.focused, user_settings_view.name);
}

/// Saves the user's colors as the theme file `name`, and makes it the
/// theme when `and_set`; says on the status bar what kept it from that.
fn save(fr: *Frame, name: []const u8, and_set: bool, arena: Allocator) Allocator.Error!void {
    if (name.len == 0) {
        fr.status = "A theme is saved under a name: type it in User Settings";
        return showSettings(fr);
    }
    const io = fr.io orelse return;
    const dir = try themesFolder(fr, arena) orelse {
        fr.status = "Not saved: there is no user file to keep themes beside";
        return;
    };
    const text = try fr.theme_settings.colorsText(arena);
    theme_files.save(arena, io, dir, name, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadName => {
            fr.status = "Not saved: a theme's name is a file's, with no folder in it";
            return;
        },
        error.CannotWrite => {
            fr.setStatus(try arena.print("Could not successfully write to '{s}'.", .{dir}));
            return;
        },
    };
    if (!and_set) return;
    try fr.theme_settings.setSaved(name);
    try fr.applyTheme();
}

/// The theme files, as rows of the themes' list, each setting its theme.
pub fn items(fr: *const Frame, arena: Allocator) Allocator.Error![]const ui.commands.Item {
    const io = fr.io orelse return &.{};
    const dir = try themesFolder(fr, arena) orelse return &.{};
    const names = try theme_files.list(arena, io, dir);
    const out = try arena.alloc(ui.commands.Item, names.len);
    for (names, out) |n, *it| it.* = .{ .name = n, .detail = "Theme file", .command = commands.set_theme, .string = n };
    return out;
}
