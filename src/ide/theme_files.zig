//! Theme files: a theme of the user's own, its `theme_color`s as config
//! text, in the folder `themes` beside the user file, named as the file
//! is, as the RAD Debugger keeps them in `%APPDATA%\raddbg\themes`
//! (`rd_theme_tree_from_name` and `RD_CmdKind_SaveTheme` in
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools).

const std = @import("std");
const Saver = @import("../saving/Saver.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const path = Io.Dir.path;

/// The folder of the theme files of the user file `user_path`.
pub fn folder(arena: Allocator, user_path: []const u8) Allocator.Error![]const u8 {
    return path.join(arena, &.{ path.dirname(user_path) orelse ".", "themes" });
}

/// Whether `name` can name a file of the folder: no folder in it.
pub fn validName(name: []const u8) bool {
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    return std.mem.findAny(u8, name, "\\/:*?\"<>|") == null;
}

/// The text of the theme file `name`, none when it cannot be read.
pub fn load(arena: Allocator, io: Io, dir: []const u8, name: []const u8) Allocator.Error!?[]const u8 {
    if (!validName(name)) return null;
    return read(arena, io, try path.join(arena, &.{ dir, name }));
}

/// The text of the theme file at `p`, a theme package's; none when it
/// cannot be read.
pub fn read(arena: Allocator, io: Io, p: []const u8) Allocator.Error!?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(io, p, arena, .limited(1 << 20)) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

/// The names of the theme files, sorted; none when there is no folder.
pub fn list(arena: Allocator, io: Io, dir: []const u8) Allocator.Error![]const []const u8 {
    var d = Io.Dir.cwd().openDir(io, dir, .{ .iterate = true }) catch return &.{};
    defer d.close(io);
    var out: std.ArrayList([]const u8) = .empty;
    var it = d.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.kind != .file) continue;
        try out.append(arena, try arena.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, out.items, {}, lessThan);
    return out.items;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.ascii.lessThanIgnoreCase(a, b);
}

pub const SaveError = error{ BadName, CannotWrite };

/// Writes `text` to the theme file `name`, making the folder if need be.
pub fn save(arena: Allocator, io: Io, saver: Saver, dir: []const u8, name: []const u8, text: []const u8) (Allocator.Error || SaveError)!void {
    if (!validName(name)) return error.BadName;
    const p = try path.join(arena, &.{ dir, name });
    Io.Dir.cwd().createDirPath(io, dir) catch return error.CannotWrite;
    saver.save(arena, io, p, text) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.CannotWrite,
    };
}
