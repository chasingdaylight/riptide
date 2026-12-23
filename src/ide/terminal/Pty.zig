//! A shell running in a pseudo terminal, which the window starts
//! (`Starter`, `shell_pty.zig`): the Terminal view reads its
//! output and writes its keys through this, and tests give one of their own.
const std = @import("std");
const Process = @import("../../project/Process.zig");

const Allocator = std.mem.Allocator;
const Pty = @This();

pub const Size = struct { columns: u16, rows: u16 };

pub const StartError = Allocator.Error || error{CannotStart};

/// A variable of a shell's environment.
pub const Var = @import("rstd").pty.Var;

/// Starts `command_line` in the folder `cwd` (the working folder if empty),
/// with `env` added to the window's environment or replacing its variables,
/// on a console of `size`; `wake` is called from another thread when
/// there is output to take or the shell ended.
pub const Starter = struct {
    ctx: ?*anyopaque = null,
    start: *const fn (ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Var, size: Size, wake: ?Process.Wake) StartError!Pty,
};

pub const VTable = struct {
    /// Appends to `out` what the shell wrote since the last call.
    take: *const fn (ctx: *anyopaque, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void,
    /// Gives `bytes` to the shell, written in order without waiting for it.
    write: *const fn (ctx: *anyopaque, bytes: []const u8) Allocator.Error!void,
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

pub fn take(self: Pty, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
    return self.vtable.take(self.ctx, gpa, out);
}

pub fn write(self: Pty, bytes: []const u8) Allocator.Error!void {
    if (bytes.len != 0) try self.vtable.write(self.ctx, bytes);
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
