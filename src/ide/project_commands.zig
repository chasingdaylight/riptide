//! The commands about the project: opening a folder as the project, and
//! its settings file.

const std = @import("std");
const file_tabs = @import("file_tabs.zig");
const Frame = @import("Frame.zig");
const Session = @import("session/Session.zig");

const Allocator = std.mem.Allocator;

/// Opens the folder `folder` as the project, in place of the one open and
/// its files (`Session.change`); the status bar says why not.
pub const openProject = Session.change;

/// Opens the folder `folder` as the project, and leaves the files as they
/// are; whether it was, the status bar saying why not.
pub fn openFolder(fr: *Frame, folder: []const u8) Allocator.Error!bool {
    const io = fr.io orelse return false;
    fr.projects.open(io, folder) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FolderNotFound => {
            fr.setStatus("Not opened: no such folder");
            return false;
        },
        else => {
            fr.setStatus("Not opened: the build's steps could not be listed");
            return false;
        },
    };
    if (fr.projects.current) |p| fr.setStatus(p.root);
    try fr.applyTheme();
    return true;
}

/// Opens the project's settings file in a text tab, written first with
/// the settings as they are when the folder has none.
pub fn openSettings(fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    const p = try fr.projects.get(io);
    var arena_state: std.heap.ArenaAllocator = .init(fr.panel_frame.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const path = try p.settingsPath(arena);
    std.Io.Dir.cwd().access(io, path, .{}) catch p.saveSettings(io) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => return fr.setStatus("The project's settings file could not be written"),
    };
    try file_tabs.openFile(fr, path);
}
