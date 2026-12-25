//! A shell running in a pseudo terminal, which the window starts
//! (`Starter`, `shell_pty.zig`): the Terminal view reads its
//! output and writes its keys through this, and tests give one of their own.
const std = @import("std");
const rstd = @import("rstd");
const Process = @import("../../project/Process.zig");

const Allocator = std.mem.Allocator;
const Pty = @This();

pub const Size = struct { columns: u16, rows: u16 };

pub const StartError = Allocator.Error || error{CannotStart};

/// A variable of a shell's environment.
pub const Var = rstd.pty.Var;

/// The program that keeps the terminal; null for Microsoft's packaged host,
/// or Windows' own where that is not there.
pub const Host = rstd.pty.Host;

/// The lock of a screen that the host writes into itself (`rstd.pty.Shared`).
pub const Lock = struct {
    io: std.Io,
    mutex: *std.Io.Mutex,

    pub fn hold(self: Lock) void {
        self.mutex.lockUncancelable(self.io);
    }

    pub fn letGo(self: Lock) void {
        self.mutex.unlock(self.io);
    }
};

/// What a shell is started on: a console of `size`, kept by `host`, whose
/// `screen` is written into where the host does that itself.
pub const On = struct { size: Size, host: ?Host = null, screen: *rstd.vt.Screen };

/// Starts `command_line` in the folder `cwd` (the working folder if empty),
/// with `env` added to the window's environment or replacing its variables,
/// on a console (`On`); `wake` is called from another thread when
/// there is output to take or the shell ended.
pub const Starter = struct {
    ctx: ?*anyopaque = null,
    start: *const fn (ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Var, on: On, wake: ?Process.Wake) Started,

    pub fn open(self: Starter, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Var, on: On, wake: ?Process.Wake) StartError!Pty {
        return switch (self.start(self.ctx, gpa, command_line, cwd, env, on, wake)) {
            .pty => |p| p,
            .out_of_memory => error.OutOfMemory,
            .cannot_start => error.CannotStart,
        };
    }
};

/// What a start gives. No function here returns an error: its number is
/// another one in a program compiled apart, as the window's may be.
pub const Started = union(enum) {
    pty: Pty,
    out_of_memory,
    cannot_start,

    pub fn of(result: StartError!Pty) Started {
        return .{ .pty = result catch |err| return switch (err) {
            error.OutOfMemory => .out_of_memory,
            error.CannotStart => .cannot_start,
        } };
    }
};

pub const VTable = struct {
    /// Appends to `out` what the shell wrote since the last call; false
    /// when out of memory.
    take: *const fn (ctx: *anyopaque, gpa: Allocator, out: *std.ArrayList(u8)) bool,
    /// Gives `bytes` to the shell, written in order without waiting for
    /// it; false when out of memory.
    write: *const fn (ctx: *anyopaque, bytes: []const u8) bool,
    resize: *const fn (ctx: *anyopaque, size: Size) void,
    /// The shell's exit code once it ended and its output was all taken.
    exitCode: *const fn (ctx: *anyopaque) ?u32,
    /// Ends the shell and what it started; its exit code comes after.
    kill: *const fn (ctx: *anyopaque) void,
    /// Ends the shell and what it started, and frees the pty.
    close: *const fn (ctx: *anyopaque) void,
};

ctx: *anyopaque,
vtable: *const VTable,
/// Set where the host writes into the screen itself: then `take` gives
/// nothing, the screen's answers are the host's, `resize` gives the screen its
/// size too, and the screen is used only while this is held. Nothing here is
/// called while it is, but `write` and `exitCode`.
lock: ?Lock = null,

pub fn take(self: Pty, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
    if (!self.vtable.take(self.ctx, gpa, out)) return error.OutOfMemory;
}

pub fn write(self: Pty, bytes: []const u8) Allocator.Error!void {
    if (bytes.len != 0 and !self.vtable.write(self.ctx, bytes)) return error.OutOfMemory;
}

pub fn resize(self: Pty, size: Size) void {
    self.vtable.resize(self.ctx, size);
}

pub fn exitCode(self: Pty) ?u32 {
    return self.vtable.exitCode(self.ctx);
}

pub fn kill(self: Pty) void {
    self.vtable.kill(self.ctx);
}

pub fn close(self: Pty) void {
    self.vtable.close(self.ctx);
}
