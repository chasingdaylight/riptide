//! The interface from a DLL (#785): `riptide-ui.dll` beside the program,
//! copied to a folder of its own (`live/N`) and loaded from there, so that a
//! build can write the next one while this one runs. When it has, the window
//! goes over to it by itself. An older DLL stays loaded, as what the
//! interface keeps may still point into it.

const std = @import("std");
const rstd = @import("rstd");
const current = @import("current.zig");
const layouts = @import("layouts.zig");
const line = @import("table.zig");

const Allocator = std.mem.Allocator;
const reload = rstd.reload;

const Live = @This();

/// How many looks a DLL that is not whole is given to become so.
const patience = 40;

gpa: Allocator,
io: std.Io,
/// The DLL as the build writes it, and the folder of its copies.
path: []const u8,
folder: []const u8,
watch: reload.Watch,
/// The hashes of the DLL in use.
shared: u64,
state: u64,
tries: u8 = 0,

pub const Error = error{
    /// No DLL is there, or it is no DLL of RIPTIDE's.
    NoInterface,
    /// It was built from other sources than this program.
    OtherInterface,
} || Allocator.Error;

/// Loads the interface beside the program and makes it the current one;
/// `arena` holds the paths. The older copies are deleted.
pub fn init(gpa: Allocator, arena: Allocator, io: std.Io) Error!Live {
    const dir = std.process.executableDirPathAlloc(io, arena) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.NoInterface,
    };
    const path = try std.Io.Dir.path.join(arena, &.{ dir, "riptide-ui.dll" });
    const folder = try std.Io.Dir.path.join(arena, &.{ dir, "live" });
    try reload.prune(gpa, io, folder, 0);
    var self: Live = .{ .gpa = gpa, .io = io, .path = path, .folder = folder, .watch = .init(io, path), .shared = try layouts.shared(gpa), .state = 0 };
    const got = self.load() catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.NotWhole, error.NotLoaded => error.NoInterface,
    };
    if (got.shared != self.shared) return error.OtherInterface;
    self.state = got.state;
    current.table = got.table;
    return self;
}

/// Looks for a new DLL and goes over to it with the state of `ui`; what the
/// status bar is to say of it, if there was one. Only for the window's own
/// message loop, where no function of the interface is running.
pub fn look(self: *Live, ui: *line.Handle) ?[]const u8 {
    const stamp = self.watch.look(self.io) orelse return null;
    const got = self.load() catch |err| {
        self.tries += 1;
        if (err == error.NotWhole and self.tries < patience) return null;
        self.take(stamp);
        return switch (err) {
            error.OutOfMemory => "The new interface was not loaded: out of memory",
            error.NotWhole => "The new interface was not loaded: its files are not whole",
            error.NotLoaded => "The new interface was not loaded: Windows refused it",
        };
    };
    self.take(stamp);
    if (got.shared != self.shared) return "The new interface does not fit the running window: start RIPTIDE again to use it";
    if (got.state != self.state) return "The new interface keeps its state in another layout: start RIPTIDE again to use it";
    if (got.table.adopt(ui) != .ok) return "The new interface was not taken: out of memory";
    current.table = got.table;
    reload.prune(self.gpa, self.io, self.folder, 2) catch {};
    return "The interface was reloaded";
}

fn take(self: *Live, stamp: reload.Stamp) void {
    self.watch.take(stamp);
    self.tries = 0;
}

fn load(self: *Live) error{ NotWhole, NotLoaded, OutOfMemory }!line.Exports {
    const copy = reload.copy(self.gpa, self.io, self.path, self.folder) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        // a build still has it, or has yet to write its PDB
        else => error.NotWhole,
    };
    defer self.gpa.free(copy);
    var lib = rstd.dll.WinDll.open(copy) catch return error.NotLoaded;
    const Get = *const fn (gpa: *const Allocator, out: *line.Exports) callconv(.c) bool;
    const get = lib.lookup(Get, "riptideInterface") orelse return error.NotLoaded;
    var out: line.Exports = undefined;
    return if (get(&self.gpa, &out)) out else error.OutOfMemory;
}
