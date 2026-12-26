//! The commands of `riptide ui`: its table (the interface library's, the
//! panels', a command for each view, and its own), and its own commands.
//!
//! After the entries of `RD_CmdTable` and `RD_ViewTabFastPathTable`
//! (`src/raddbg/raddbg.mdesk`) for what RIPTIDE has, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const build_commands = @import("build_commands.zig");
const debugger_commands = @import("debugger/commands.zig");
const attach_commands = @import("debugger/attach.zig");
const crash_dump = @import("debugger/crash_dump.zig");
const breakpoint_commands = @import("debugger/breakpoint_commands.zig");
const path_map_commands = @import("debugger/path_map_commands.zig");
const target_commands = @import("debugger/target_commands.zig");
const code_commands = @import("code_commands.zig");
const file_actions = @import("file_actions.zig");
const find_in_files = @import("find_in_files.zig");
const new_project = @import("new_project.zig");
const line_commands = @import("line_commands.zig");
const cursor_commands = @import("cursor_commands.zig");
const whitespace = @import("whitespace.zig");
const design_commands = @import("design_commands.zig");
const views = @import("views.zig");
const git_blame = @import("git_blame.zig");
const git_view = @import("git_view.zig");
const packages = @import("packages.zig");
const sessions_view = @import("sessions_view.zig");
const git_commands = @import("git_commands.zig");
const git_hunks = @import("git_hunks.zig");
const terminal_view = @import("terminal_view.zig");
const agents = @import("agents/__root__.zig");
const undo_tree_view = @import("undo_tree_view.zig");

const Spec = ui.commands.Spec;

/// The IDE's own commands; each is queued by its tag's name.
pub const Kind = enum {
    exit,
    open,
    save,
    undo,
    redo,
    older_text_state,
    newer_text_state,
    search,
    search_backwards,
    find_next,
    find_prev,
    replace,
    replace_all,
    goto_line,
    inc_view_font_size,
    dec_view_font_size,
    inc_window_font_size,
    dec_window_font_size,
    reset_to_default_bindings,
    open_project,
    open_recent_project,
    project_settings,
};

const own_specs = [_]Spec{
    .{ .name = "exit", .display_name = "Exit", .icon = .x, .description = "Exits the program.", .search_tags = "quit,close,abort" },
    .{ .name = "open", .display_name = "Open", .icon = .file_outline, .description = "Opens a file.", .search_tags = "code,source,file" },
    .{ .name = "save", .display_name = "Save", .icon = .save, .description = "Saves the current file.", .search_tags = "code,source,file,write" },
    .{ .name = "undo", .display_name = "Undo", .icon = .undo, .description = "Undoes the previous action." },
    .{ .name = "redo", .display_name = "Redo", .icon = .redo, .description = "Redoes the first previously undone action." },
    .{ .name = "older_text_state", .display_name = "Older Text State", .description = "Goes to the state of the text made before this one, on any branch of the undo history, as Vim's g- does.", .search_tags = "undo,history,tree,branch,earlier,time" },
    .{ .name = "newer_text_state", .display_name = "Newer Text State", .description = "Goes to the state of the text made after this one, on any branch of the undo history, as Vim's g+ does.", .search_tags = "redo,history,tree,branch,later,time" },
    .{ .name = "search", .display_name = "Search", .icon = .find, .description = "Begins searching within the active interface.", .search_tags = "sort,search,filter,find" },
    .{ .name = "search_backwards", .display_name = "Search Backwards", .icon = .find, .description = "Begins searching backwards within the active interface.", .search_tags = "sort,search,filter,find" },
    .{ .name = "find_next", .display_name = "Find Next", .icon = .find, .description = "Searches the current code file forward (from the cursor) for the last searched string." },
    .{ .name = "find_prev", .display_name = "Find Previous", .icon = .find, .description = "Searches the current code file backwards (from the cursor) for the last searched string." },
    .{ .name = "replace", .display_name = "Replace", .description = "Replaces the match the cursor selects with a string, and finds the next.", .search_tags = "search,find,substitute" },
    .{ .name = "replace_all", .display_name = "Replace All", .description = "Replaces every match of the last searched string with the last replacement.", .search_tags = "search,find,substitute" },
    .{ .name = "goto_line", .display_name = "Go To Line", .description = "Jumps to a line number in the current code file." },
    .{ .name = "inc_view_font_size", .display_name = "Increase View Font Size", .description = "Increases the view's font size by one point." },
    .{ .name = "dec_view_font_size", .display_name = "Decrease View Font Size", .description = "Decreases the view's font size by one point." },
    .{ .name = "inc_window_font_size", .display_name = "Increase Window Font Size", .description = "Increases the window's font size by one point." },
    .{ .name = "dec_window_font_size", .display_name = "Decrease Window Font Size", .description = "Decreases the window's font size by one point." },
    .{ .name = "reset_to_default_bindings", .display_name = "Reset To Default Bindings", .description = "Resets all keybindings to their defaults." },
    .{ .name = "open_project", .display_name = "Open Project", .icon = .briefcase, .description = "Opens a folder as the project.", .search_tags = "project,folder,session" },
    .{ .name = "open_recent_project", .display_name = "Open Recent Project", .icon = .briefcase, .description = "Opens a recently used project.", .search_tags = "project,folder,session" },
    .{ .name = "project_settings", .display_name = "Project Settings", .icon = .gear, .description = "Opens the project's settings file.", .search_tags = "project,settings" },
};

comptime {
    for (own_specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// A command per view, named by it, that opens it in a new tab
/// (`RD_ViewTabFastPathTable`).
const view_specs = specs: {
    var out: [views.rules.len]Spec = undefined;
    for (views.rules, &out) |r, *s| s.* = .{
        .name = r.name,
        .display_name = r.title,
        .description = "Opens a " ++ r.title ++ " tab.",
        .filter_tags = "{tab_commands}",
    };
    break :specs out;
};

/// Every command of `riptide ui`.
pub const table = [_]Spec{ui.commands.run_command.spec} ++ ui.commands.controls.specs ++ ui.commands.Lister.specs ++ ui.themes.commands.specs ++ ui.panels.commands.specs ++ own_specs ++ design_commands.specs ++ build_commands.specs ++ debugger_commands.specs ++ target_commands.specs ++ attach_commands.specs ++ crash_dump.specs ++ breakpoint_commands.specs ++ path_map_commands.specs ++ code_commands.specs ++ file_actions.specs ++ find_in_files.specs ++ new_project.specs ++ line_commands.specs ++ cursor_commands.specs ++ whitespace.specs ++ git_view.specs ++ git_commands.specs ++ git_hunks.specs ++ packages.specs ++ sessions_view.specs ++ git_blame.specs ++ terminal_view.specs ++ [_]Spec{agents.reference.spec} ++ agents.acp.commands.specs ++ undo_tree_view.specs ++ view_specs;

/// The File menu's commands.
pub const file_menu = [_][]const u8{ "new_form", "open", "save", "save_as", "", "new_project", "open_project", "open_recent_project", "project_settings", "", "exit" };

/// The View menu's commands: the views', and the switch between a
/// form's text and its designer.
pub const view_menu = names: {
    var out: [views.rules.len][]const u8 = undefined;
    for (views.rules, &out) |r, *n| n.* = r.name;
    break :names out ++ [_][]const u8{ "", "view_code", "view_designer", "", "new_terminal", "new_agent_terminal", "new_agent_session" };
};

/// The Window menu's commands.
pub const window_menu = [_][]const u8{ "inc_window_font_size", "dec_window_font_size", "", "reset_to_default_bindings" };

/// The letters of the File menu's commands: the reference's for Open, the
/// projects' and Exit.
pub const file_menu_codepoints = [_]u21{ 'n', 'o', 's', 'a', 0, 'w', 'p', 'r', 't', 0, 'x' };

/// The letters of the View menu's commands.
pub const view_menu_codepoints = [_]u21{ 'f', 't', 'g', 'b', 'p', 'y', 0, 'o', 'r', 'i', 's', 0, 0, 'z', 'l', 'w', 'a', 'k', 0, 'h', 'q', 'm', 'n', 0, 'x', 'v', 0, 0, 0, 0, 0, 'u', 'e', 0, 0, 0, 0, 0, 0, 0, 0, 'c', 'd', 0, 'j', 0, 0 };

/// The letters of the Window menu's commands.
pub const window_menu_codepoints = [_]u21{ 'i', 'd', 0, 'r' };

comptime {
    std.debug.assert(file_menu.len == file_menu_codepoints.len and view_menu.len == view_menu_codepoints.len and window_menu.len == window_menu_codepoints.len);
    // the views the letters were chosen for
    std.debug.assert(views.rules.len == 40);
}
