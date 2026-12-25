//! A pty of the tests' own for terminal tabs: it starts no program, keeps
//! what was written to it and gives the output a test puts in it.

const std = @import("std");
const vt = @import("rstd").vt;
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
    host: ?Pty.Host = null,
    /// With the host `server`, which writes into it itself (`draw`).
    screen: ?*vt.Screen = null,
    mutex: std.Io.Mutex = .init,
    output: std.ArrayList(u8) = .empty,
    written: std.ArrayList(u8) = .empty,
    exit: ?u32 = null,
    closed: usize = 0,
    kills: usize = 0,

    pub fn deinit(self: *Fake) void {
        self.output.deinit(testing.allocator);
        self.written.deinit(testing.allocator);
    }

    pub fn start(ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Pty.Var, on: Pty.On, wake: ?Process.Wake) Pty.Started {
        _ = gpa;
        _ = wake;
        const self: *Fake = @ptrCast(@alignCast(ctx orelse return .cannot_start));
        self.starts += 1;
        self.command = command_line;
        self.cwd = cwd;
        self.env = env;
        self.size = on.size;
        self.host = on.host;
        self.exit = null;
        if (on.host == .server) self.screen = on.screen;
        return .{ .pty = .{ .ctx = self, .vtable = &vtable, .lock = if (on.host == .server) .{ .io = testing.io, .mutex = &self.mutex } else null } };
    }

    /// Writes into the screen as the host `server` does.
    pub fn draw(self: *Fake, text: []const u8) void {
        self.mutex.lockUncancelable(testing.io);
        defer self.mutex.unlock(testing.io);
        if (self.screen) |s| s.feed(text);
    }

    const vtable: Pty.VTable = .{ .take = take, .write = write, .resize = resize, .exitCode = exitCode, .kill = kill, .close = close };

    fn of(ctx: *anyopaque) *Fake {
        return @ptrCast(@alignCast(ctx));
    }

    fn take(ctx: *anyopaque, gpa: Allocator, out: *std.ArrayList(u8)) bool {
        const self = of(ctx);
        out.appendSlice(gpa, self.output.items) catch return false;
        self.output.clearRetainingCapacity();
        return true;
    }

    fn write(ctx: *anyopaque, bytes: []const u8) bool {
        of(ctx).written.appendSlice(testing.allocator, bytes) catch return false;
        return true;
    }

    fn resize(ctx: *anyopaque, size: Pty.Size) void {
        const self = of(ctx);
        self.size = size;
        self.mutex.lockUncancelable(testing.io);
        defer self.mutex.unlock(testing.io);
        if (self.screen) |s| s.resize(size.columns, size.rows) catch {};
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
        const self = of(ctx);
        self.closed += 1;
        self.screen = null;
    }
};
