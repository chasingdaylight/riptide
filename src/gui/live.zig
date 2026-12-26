//! The interface from a DLL (#785): `riptide-ui.dll` beside the program,
//! copied to a folder of its own (`live/N`) and loaded from there, so that a
//! build can write the next one while this one runs. When it has, the window
//! goes over to it by itself: with what the interface keeps as it is, or,
//! where the layout of that is another, by way of its written form
//! (`over.zig`). An older DLL stays loaded, as what the interface keeps may
//! still point into it.

const std = @import("std");
const rstd = @import("rstd");
const current = @import("current.zig");
const layouts = @import("layouts.zig");
const line = @import("table.zig");
const over = @import("over.zig").over;
const win32 = rstd.win32.everything;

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
/// A DLL whose state has another layout, while the interface is in the
/// middle of something, and what that is.
waiting: ?line.Exports = null,
waits: []const u8 = "",
/// What `look` says.
said: [200]u8 = undefined,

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

/// Looks for a new DLL and goes over to it with the state of `ui.*`, which
/// is another interface after a change of its layout; what the status bar
/// is to say of it, if anything. Only for the window's own message loop,
/// where no function of the interface is running.
pub fn look(self: *Live, start: *const line.Start, ui: **line.Handle, hwnd: win32.HWND) ?[]const u8 {
    if (self.watch.look(self.io)) |stamp| {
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
        self.waiting = null;
        if (got.shared != self.shared) return "The new interface does not fit the running window: start RIPTIDE again to use it";
        if (got.state != self.state) {
            self.waiting = got;
            self.waits = "";
        } else {
            if (got.table.adopt(ui.*) != .ok) return "The new interface was not taken: out of memory";
            return self.took(got);
        }
    }
    const got = self.waiting orelse return null;
    switch (over(current.table, got.table, start, ui.*, hwnd)) {
        .done => |next| {
            self.waiting = null;
            self.state = got.state;
            ui.* = next;
            return self.took(got);
        },
        .waits => |why| {
            // said once for each thing it waits for
            if (std.mem.eql(u8, why, self.waits)) return null;
            self.waits = why;
            return self.say("The new interface waits until {s}", .{why});
        },
        .refused => |part| {
            self.waiting = null;
            if (part.len == 0) return "The new interface was not taken: what the old one keeps could not be written, or memory ran out";
            return self.say("The new interface was not taken, as it cannot read the {s}: the old one goes on", .{part});
        },
    }
}

fn took(self: *Live, got: line.Exports) []const u8 {
    current.table = got.table;
    reload.prune(self.gpa, self.io, self.folder, 2) catch {};
    return "The interface was reloaded";
}

fn say(self: *Live, comptime fmt: []const u8, args: anytype) []const u8 {
    return std.mem.print(&self.said, fmt, args) catch "The new interface was not taken";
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
