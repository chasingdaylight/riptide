//! The lister's rows besides the commands: the recent projects, then the
//! project's files, in the order of the RAD Debugger's `open_palette`
//! (`query:recent_projects` before `query:source_files`, `rd_frame`,
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools); `open_recent_project` lists the
//! recent projects alone. Symbols wait for the language servers.

const std = @import("std");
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
    if (!palette and !std.mem.eql(u8, l.filter_tag, recent_projects)) return &.{};
    var out: std.ArrayList(Item) = .empty;
    for (fr.projects.recent.items) |r| try out.append(arena, .{ .name = path.basename(r), .detail = r, .command = "open_project", .string = r });
    if (!palette) return out.items;
    const io = fr.io orelse return out.items;
    const p = try fr.projects.get(io);
    for (try p.files(io)) |f| {
        const rel = relative(p.root, f);
        try out.append(arena, .{ .name = path.basename(rel), .detail = path.dirname(rel) orelse "", .command = "open", .string = f });
    }
    return out.items;
}

/// `file` without the folder `root` it is in.
fn relative(root: []const u8, file: []const u8) []const u8 {
    if (root.len == 0 or !std.mem.startsWith(u8, file, root)) return file;
    return std.mem.trimStart(u8, file[root.len..], "/\\");
}
