//! The user's file, where `riptide ui` keeps its settings between runs:
//! `%APPDATA%\riptide\default.riptide_user` unless another is named, as the
//! RAD Debugger keeps its windows in `%APPDATA%\raddbg\default.raddbg_user`
//! (`rd_init`, `src/raddbg/raddbg_core.c`, commit d33d0a49 of
//! EpicGames/raddebugger). It holds the layout, the key bindings, the theme
//! and the fonts as config text (`panels.config`, `commands.KeyMap`,
//! `themes.Settings`, `font_settings`).

const std = @import("std");
const Saver = @import("../saving/Saver.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// The file under `%APPDATA%`, none without that variable.
pub fn defaultPath(arena: Allocator, environ: *const std.process.Environ.Map) Allocator.Error!?[]const u8 {
    const app_data = environ.get("APPDATA") orelse return null;
    return try std.fs.path.join(arena, &.{ app_data, "riptide", "default.riptide_user" });
}

/// The file's text, none when it cannot be read: a first run has none.
pub fn load(arena: Allocator, io: Io, path: []const u8) Allocator.Error!?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(1 << 20)) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

pub const SaveError = Io.Dir.CreateDirPathError || Saver.Error;

/// Writes `text` to the file, making its folder if need be.
pub fn save(gpa: Allocator, io: Io, saver: Saver, path: []const u8, text: []const u8) SaveError!void {
    if (std.fs.path.dirname(path)) |dir| try Io.Dir.cwd().createDirPath(io, dir);
    try saver.save(gpa, io, path, text);
}
