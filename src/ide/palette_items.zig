//! The lister's rows besides the commands: the focused tab's and the
//! window's settings, the recent projects, the user's and the project's
//! settings (`palette_settings.zig`), then the project's files, in the
//! order of the RAD Debugger's `open_palette` (`rd_frame`,
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools), then the workspace's symbols
//! matching what is typed. `open_recent_project` lists the recent projects
//! alone, `goto_symbol` the symbols, and the places a language server gave
//! (`navigate.zig`) their own list; the themes' list has the theme files
//! after the presets.

const std = @import("std");
const navigate = @import("assist/navigate.zig");
const palette_settings = @import("palette_settings.zig");
const theme_commands = @import("theme_commands.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const path = std.Io.Dir.path;

/// The lister's tag for the recent projects alone.
pub const recent_projects = "recent_projects";

/// The items for the lister as it is open, in `arena`.
pub fn of(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const l = &fr.lister;
    if (!l.open) return &.{};
    const palette = l.commands and l.filter_tag.len == 0;
    if (!palette) {
        if (std.mem.eql(u8, l.filter_tag, navigate.locations_tag)) return fr.assist.nav.items;
        if (std.mem.eql(u8, l.filter_tag, navigate.symbols_tag)) return symbols(fr, arena);
        if (std.mem.eql(u8, l.filter_tag, ui.themes.commands.themes)) return theme_commands.items(fr, arena);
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
