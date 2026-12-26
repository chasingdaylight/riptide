//! The lister's rows besides the commands: the focused tab's and the
//! window's settings, the recent projects, the user's and the project's
//! settings (`palette_settings.zig`), then the project's files, in the
//! order of the RAD Debugger's `open_palette` (`rd_frame`,
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools), then the workspace's symbols
//! matching what is typed. `open_recent_project` lists the recent projects
//! alone, `select_configuration` the build configurations, `goto_symbol`
//! the symbols, `new_terminal` the terminal profiles, `new_agent_terminal` the agents', `new_agent_session` the agents of the Agent Client Protocol, `continue_agent_session` an agent's sessions, `set_agent_option` an agent's options and their choices, `attach_file_to_agent` the project's files, `git_switch_branch` the branches, the target commands the targets, `step_into_function` the calls of a line, `attach` the processes that run, and the places a language server gave
//! (`navigate.zig`) their own list; the themes' list has the theme files
//! after the presets.

const std = @import("std");
const navigate = @import("assist/navigate.zig");
const palette_settings = @import("palette_settings.zig");
const attach_commands = @import("debugger/attach.zig");
const step_into_function = @import("debugger/step_into_function.zig");
const path_map_commands = @import("debugger/path_map_commands.zig");
const target_commands = @import("debugger/target_commands.zig");
const git_commands = @import("git_commands.zig");
const terminal_view = @import("terminal_view.zig");
const agents = @import("agents/__root__.zig");
const theme_commands = @import("theme_commands.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const path = std.Io.Dir.path;

/// The lister's tag for the recent projects alone.
pub const recent_projects = "recent_projects";

/// The lister's tag for the project's build configurations.
pub const configurations = "configurations";

/// The items for the lister as it is open, in `arena`.
pub fn of(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const l = &fr.lister;
    if (!l.open) return &.{};
    const palette = l.commands and l.filter_tag.len == 0;
    if (!palette) {
        if (std.mem.eql(u8, l.filter_tag, navigate.locations_tag)) return fr.assist.nav.items;
        if (std.mem.eql(u8, l.filter_tag, navigate.symbols_tag)) return symbols(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, ui.themes.commands.themes)) return theme_commands.items(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, configurations)) return configurationItems(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, terminal_view.profiles_tag)) return terminal_view.items(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, terminal_view.agents_tag)) return terminal_view.agentItems(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, agents.acp.commands.agents_tag)) return agents.acp.commands.items(fr, arena);
        for ([_][]const u8{ agents.acp.sessions.agents_tag, agents.acp.sessions.sessions_tag }) |tag| if (std.mem.eql(u8, l.filter_tag, tag)) return agents.acp.sessions.items(fr, tag, arena);
        for ([_][]const u8{ agents.acp.options.options_tag, agents.acp.options.choices_tag }) |tag| if (std.mem.eql(u8, l.filter_tag, tag)) return agents.acp.options.items(fr, tag, arena);
        if (std.mem.eql(u8, l.filter_tag, agents.acp.attach.files_tag)) return agents.acp.attach.items(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, git_commands.branches_tag) or std.mem.eql(u8, l.filter_tag, git_commands.delete_tag)) return git_commands.branchItems(fr, arena, l.filter_tag);
        if (std.mem.eql(u8, l.filter_tag, attach_commands.processes_tag)) return attach_commands.items(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, attach_commands.debuggees_tag)) return attach_commands.debuggeeItems(fr, arena);
        if (std.mem.startsWith(u8, l.filter_tag, target_commands.tag_prefix)) return target_commands.items(fr, arena, l.filter_tag);
        if (std.mem.eql(u8, l.filter_tag, step_into_function.calls_tag)) return step_into_function.items(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, path_map_commands.folders_tag)) return path_map_commands.items(fr, arena);
        if (!std.mem.eql(u8, l.filter_tag, recent_projects)) return &.{};
    }
    var out: std.ArrayList(Item) = .empty;
    if (palette) try palette_settings.tabAndWindow(fr, arena, &out);
    for (fr.projects.recent.items) |r| try out.append(arena, .{ .name = path.basename(r), .detail = r, .command = "open_project", .string = r });
    if (!palette) return out.items;
    try palette_settings.userAndProject(fr, arena, &out);
    if (fr.io) |io| {
        const p = try fr.projects.get(io);
        for (try p.files(io)) |f| {
            const rel = relative(p.root, f);
            try out.append(arena, .{ .name = path.basename(rel), .detail = path.dirname(rel) orelse "", .command = "open", .string = f });
        }
    }
    try out.appendSlice(arena, try symbols(fr, arena));
    return out.items;
}

/// The project's build configurations, the current one's detail saying so.
fn configurationItems(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const io = fr.io orelse return &.{};
    const s = &(try fr.projects.get(io)).settings;
    const now = s.current();
    var out: std.ArrayList(Item) = .empty;
    for (s.configurations) |c| {
        var detail: std.ArrayList(u8) = .empty;
        if (now) |n| if (std.mem.eql(u8, n.name, c.name)) try detail.appendSlice(arena, "current; ");
        try detail.print(arena, "{s} {s} {s}", .{ if (c.optimize.len != 0) c.optimize else "default", c.target, c.options });
        try out.append(arena, .{ .name = c.name, .detail = detail.items, .command = "select_configuration", .string = c.name });
    }
    return out.items;
}

/// The symbols matching what is typed, asked for as it changes.
fn symbols(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const needle = fr.lister.needle();
    try navigate.askSymbols(fr, needle);
    return navigate.symbolRows(fr, arena, needle);
}

/// `file` without the folder `root` it is in.
fn relative(root: []const u8, file: []const u8) []const u8 {
    if (root.len == 0 or !std.mem.startsWith(u8, file, root)) return file;
    return std.mem.trimStart(u8, file[root.len..], "/\\");
}
