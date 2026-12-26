//! The View menu's commands: the views used all the time, the switch
//! between a form's text and its designer, and three submenus with the
//! other views, so that the menu fits a window of the size RIPTIDE opens
//! with (#901).

const std = @import("std");
const views = @import("views.zig");
const Submenu = @import("../ui/__root__.zig").panels.menus.Submenu;

pub const menu = [_][]const u8{
    "files",    "toolbox",        "properties",   "symbols",       "undo_tree",    "",
    "output",   "problems",       "find_results", "tests",         "",             "git",
    "git_diff", "",               "text",         "designer",      "view_code",    "view_designer",
    "",         "debugger_views", "agents_views", "general_views", "new_terminal",
};

pub const codepoints = [_]u21{
    'f', 'b', 'p', 'y', 'u', 0,
    'o', 'r', 's', 't', 0,   'g',
    'i', 0,   'x', 'n', 'c', 'd',
    0,   'e', 'a', 'l', 'w',
};

pub const submenus = [_]Submenu{
    .{
        .name = "debugger_views",
        .title = "Debugger",
        .items = &.{ "watch", "locals", "registers", "memory", "disasm", "", "call_stack", "threads", "processes", "modules", "", "breakpoints", "targets", "file_path_maps", "", "globals", "thread_locals", "types", "procedures" },
        .codepoints = &.{ 'w', 'l', 'r', 'y', 'd', 0, 'c', 't', 'p', 'm', 0, 'b', 'g', 'f', 0, 'o', 'h', 'e', 'u' },
    },
    .{
        .name = "agents_views",
        .title = "Terminals and Agents",
        .items = &.{ "terminal", "new_agent_terminal", "", "agent", "new_agent_session", "agent_command", "agent_changes", "proposed_edit" },
        .codepoints = &.{ 't', 'n', 0, 'a', 's', 'c', 'h', 'p' },
    },
    .{
        .name = "general_views",
        .title = "Settings and Logs",
        .items = &.{ "user_settings", "project_theme", "", "packages", "sessions", "", "zig_server_log", "c_server_log" },
        .codepoints = &.{ 'u', 'p', 0, 'k', 's', 0, 'z', 'c' },
    },
};

fn count(name: []const u8) usize {
    var n: usize = 0;
    for (menu) |m| n += @intFromBool(std.mem.eql(u8, m, name));
    for (submenus) |s| for (s.items) |m| {
        n += @intFromBool(std.mem.eql(u8, m, name));
    };
    return n;
}

comptime {
    @setEvalBranchQuota(100_000);
    std.debug.assert(menu.len == codepoints.len);
    for (views.rules) |r| if (count(r.name) != 1) @compileError("the View menu has not the view " ++ r.name ++ " once");
    for (submenus) |s| if (count(s.name) != 1) @compileError("the View menu does not open " ++ s.name);
}
