//! The theme's commands in the window (`ui.themes.commands`): the theme
//! file a theme names read from the themes folder, or an installed theme
//! package's file named by its title (#418), the theme built again
//! when it changes, `edit_user_theme` showing the User Settings view and
//! `edit_project_theme` the Project Theme view, and a theme saved to a
//! file. A command changes the project's theme when it is for a Project
//! Theme tab, or run with one focused, as the reference's run on the
//! settings of the view they are run from (`rd_regs()->cfg`); else the
//! user's. The project's settings file is written as its theme changes.

const std = @import("std");
const theme_files = @import("theme_files.zig");
const ui = @import("../ui/__root__.zig");
const user_settings_view = @import("user_settings_view.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const commands = ui.themes.commands;

/// Whose theme is changed.
pub const Target = enum { user, project };

/// Runs `c` if it is a theme's; whether it was.
pub fn run(fr: *Frame, c: ui.commands.Queue.Cmd, arena: Allocator) Allocator.Error!bool {
    const target = targetOf(fr, c.regs.tab);
    const settings = try settingsOf(fr, target);
    switch (try commands.run(settings, c, try themeFile(fr, settings, arena))) {
        .not_theme => return false,
        .edit => try showSettings(fr, user_settings_view.name),
        .edit_project => try showSettings(fr, user_settings_view.project_name),
        .set => try changed(fr, target),
        .save => |s| try save(fr, target, s.name, s.and_set, arena),
    }
    return true;
}

/// The project's theme when the tab `tab_id` (else the focused one) shows
/// it; the user's otherwise.
fn targetOf(fr: *Frame, tab_id: u64) Target {
    if (fr.io == null) return .user;
    const tab = (if (tab_id != 0) fr.tree.tabFromId(tab_id) else null) orelse fr.tree.focused.selected_tab orelse return .user;
    return if (std.mem.eql(u8, tab.view, user_settings_view.project_name)) .project else .user;
}

/// The settings of `target`'s theme; the user's when there is no project,
/// which needs the window's `io`.
pub fn settingsOf(fr: *Frame, target: Target) Allocator.Error!*ui.themes.Settings {
    const io = fr.io orelse return &fr.theme_settings;
    return switch (target) {
        .user => &fr.theme_settings,
        .project => &(try fr.projects.get(io)).settings.theme,
    };
}

/// The project's theme; none without the window's `io`.
pub fn projectTheme(fr: *Frame) Allocator.Error!?*const ui.themes.Settings {
    if (fr.io == null) return null;
    return try settingsOf(fr, .project);
}

/// Builds the theme again after `target`'s changed, writing the project's
/// settings file for the project's.
pub fn changed(fr: *Frame, target: Target) Allocator.Error!void {
    if (target == .project) if (fr.io) |io| {
        const p = try fr.projects.get(io);
        p.saveSettings(io) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotWrite => fr.status = "The project's settings file could not be written",
        };
    };
    try fr.applyTheme();
}

/// The text of the theme file `settings` names, if it is one and can be
/// read: the user's file of that name, else the theme package's of that
/// title.
pub fn themeFile(fr: *const Frame, settings: *const ui.themes.Settings, arena: Allocator) Allocator.Error!?[]const u8 {
    if (!settings.namesFile()) return null;
    const io = fr.io orelse return null;
    if (try themesFolder(fr, arena)) |dir| if (try theme_files.load(arena, io, dir, settings.theme)) |text| return text;
    for (try fr.packages.themes(arena)) |t| if (std.mem.eql(u8, t.title, settings.theme)) return theme_files.read(arena, io, t.path);
    return null;
}

/// The folder of the theme files, beside the user file; none without one.
pub fn themesFolder(fr: *const Frame, arena: Allocator) Allocator.Error!?[]const u8 {
    const user = fr.user_path orelse return null;
    return try theme_files.folder(arena, user);
}

/// Focuses the tab of the view `view`, opening one in the focused panel
/// when there is none.
fn showSettings(fr: *Frame, view: []const u8) Allocator.Error!void {
    const tree = fr.tree;
    var it: ?*ui.panels.Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) for (p.tabs.items) |t| {
        if (!std.mem.eql(u8, t.view, view)) continue;
        tree.focusTab(p, t);
        tree.focusPanel(p);
        return;
    };
    _ = try tree.openTab(tree.focused, view);
}

/// Saves `target`'s colors as the theme file `name`, and makes it its
/// theme when `and_set`; says on the status bar what kept it from that.
fn save(fr: *Frame, target: Target, name: []const u8, and_set: bool, arena: Allocator) Allocator.Error!void {
    if (name.len == 0) {
        fr.status = "A theme is saved under a name: type it in its settings";
        return showSettings(fr, switch (target) {
            .user => user_settings_view.name,
            .project => user_settings_view.project_name,
        });
    }
    const io = fr.io orelse return;
    const dir = try themesFolder(fr, arena) orelse {
        fr.status = "Not saved: there is no user file to keep themes beside";
        return;
    };
    const settings = try settingsOf(fr, target);
    const text = try settings.colorsText(arena);
    theme_files.save(arena, io, fr.documents.saver, dir, name, text) catch |err| switch (err) {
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
    try settings.setSaved(name);
    try changed(fr, target);
}

/// The theme files, then the theme packages' themes by title (one a file
/// of the same name hides), as rows of the themes' list, each setting its
/// theme.
pub fn items(fr: *const Frame, arena: Allocator) Allocator.Error![]const ui.commands.Item {
    const io = fr.io orelse return &.{};
    const names = if (try themesFolder(fr, arena)) |dir| try theme_files.list(arena, io, dir) else &.{};
    var out: std.ArrayList(ui.commands.Item) = .empty;
    for (names) |n| try out.append(arena, .{ .name = n, .detail = "Theme file", .command = commands.set_theme, .string = n });
    for (try fr.packages.themes(arena)) |t| {
        const hidden = for (names) |n| {
            if (std.mem.eql(u8, n, t.title)) break true;
        } else false;
        if (!hidden) try out.append(arena, .{ .name = t.title, .detail = "Theme package", .command = commands.set_theme, .string = t.title });
    }
    return out.items;
}
