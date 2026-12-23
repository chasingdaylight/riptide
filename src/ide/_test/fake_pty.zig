//! A pty of the tests' own for terminal tabs: it starts no program, keeps
//! what was written to it and gives the output a test puts in it.

const std = @import("std");
const Process = @import("../../project/Process.zig");
const Pty = @import("../terminal/Pty.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;

pub const Fake = struct {
    starts: usize = 0,
    command: []const u8 = "",
    cwd: []const u8 = "",
    env: []const Pty.Var = &.{},
    size: Pty.Size = .{ .columns = 0, .rows = 0 },
    output: std.ArrayList(u8) = .empty,
    written: std.ArrayList(u8) = .empty,
    exit: ?u32 = null,
    closed: usize = 0,
    kills: usize = 0,

    pub fn deinit(self: *Fake) void {
        self.output.deinit(testing.allocator);
        self.written.deinit(testing.allocator);
    }

    pub fn start(ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Pty.Var, size: Pty.Size, wake: ?Process.Wake) Pty.StartError!Pty {
        _ = gpa;
        _ = wake;
        const self: *Fake = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
        self.starts += 1;
        self.command = command_line;
        self.cwd = cwd;
        self.env = env;
        self.size = size;
        self.exit = null;
        return .{ .ctx = self, .vtable = &vtable };
    }

    const vtable: Pty.VTable = .{ .take = take, .write = write, .resize = resize, .exitCode = exitCode, .kill = kill, .close = close };

    fn of(ctx: *anyopaque) *Fake {
        return @ptrCast(@alignCast(ctx));
    }

    fn take(ctx: *anyopaque, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
        const self = of(ctx);
        try out.appendSlice(gpa, self.output.items);
        self.output.clearRetainingCapacity();
    }

    fn write(ctx: *anyopaque, bytes: []const u8) Allocator.Error!void {
        try of(ctx).written.appendSlice(testing.allocator, bytes);
    }

    fn resize(ctx: *anyopaque, size: Pty.Size) void {
        of(ctx).size = size;
    }

    fn exitCode(ctx: *anyopaque) ?u32 {
        return of(ctx).exit;
    }

    fn kill(ctx: *anyopaque) void {
        const self = of(ctx);
        self.kills += 1;
        self.exit = 1;
    }

    fn close(ctx: *anyopaque) void {
        of(ctx).closed += 1;
    }
};
