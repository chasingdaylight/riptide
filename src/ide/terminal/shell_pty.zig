//! The Terminal view's shells as the window starts them (#297, #512): each
//! on a pseudo terminal of its own (`rstd.pty`), which ends it and what it
//! started when the tab is closed. A thread reads the terminal's output,
//! another writes its input as it is given, so that a shell that does not
//! read holds up no one, and a third waits for the shell to end, then hangs
//! the terminal up, which ends the output once the last of it is read and
//! the input's writes. With rstd's own console server there is no output to
//! read: it writes into the view's screen, with the shell's `screen_lock`
//! held, and tells of it once until the view looks.
const std = @import("std");
const rstd = @import("rstd");
const Pty = @import("Pty.zig");
const Wake = @import("../../project/Process.zig").Wake;

const Allocator = std.mem.Allocator;
const Io = std.Io;
const SystemPty = rstd.pty.Pty;

const Shell = struct {
    gpa: Allocator,
    io: Io,
    pty: SystemPty,
    wake: ?Wake,
    /// For the host that writes into the screen itself.
    screen_lock: Io.Mutex = .init,
    changed: rstd.pty.Shared.Changed = .{ .func = wakeOf },
    /// None where there is no output to read.
    reader: ?std.Thread = null,
    watcher: std.Thread = undefined,
    writer: std.Thread = undefined,
    mutex: Io.Mutex = .init,
    /// Under `mutex`.
    output: std.ArrayList(u8) = .empty,
    /// Set by the reader when the output ended; under `mutex`.
    ended: bool = false,
    /// Set by the watcher before it hangs the terminal up; under `mutex`.
    hung_up: bool = false,
    /// What waits to be written to the terminal; under `mutex`.
    input: std.ArrayList(u8) = .empty,
    /// Set when the writer is to end; under `mutex`.
    closing: bool = false,
    /// Signaled when there is input to write, and at `closing`.
    input_ready: Io.Condition = .init,

    fn read(self: *Shell) void {
        var buf: [8192]u8 = undefined;
        while (true) {
            const n = self.pty.read(&buf);
            if (n == 0) break;
            self.mutex.lockUncancelable(self.io);
            const kept = self.output.appendSlice(self.gpa, buf[0..n]);
            self.mutex.unlock(self.io);
            kept catch break;
            self.wakeUp();
        }
        self.end();
    }

    fn end(self: *Shell) void {
        self.mutex.lockUncancelable(self.io);
        self.ended = true;
        self.mutex.unlock(self.io);
        self.wakeUp();
    }

    fn wakeOf(ctx: ?*anyopaque) void {
        shellOf(ctx.?).wakeUp();
    }

    fn writeInput(self: *Shell) void {
        var chunk: std.ArrayList(u8) = .empty;
        defer chunk.deinit(self.gpa);
        while (true) {
            self.mutex.lockUncancelable(self.io);
            while (self.input.items.len == 0 and !self.closing) self.input_ready.waitUncancelable(self.io, &self.mutex);
            if (self.closing) {
                self.mutex.unlock(self.io);
                return;
            }
            // the bytes change hands, and are written without the lock
            std.mem.swap(std.ArrayList(u8), &chunk, &self.input);
            self.mutex.unlock(self.io);
            // fails once the terminal is hung up
            self.pty.write(chunk.items) catch {
                self.mutex.lockUncancelable(self.io);
                self.closing = true;
                self.input.clearRetainingCapacity();
                self.mutex.unlock(self.io);
                return;
            };
            chunk.clearRetainingCapacity();
        }
    }

    /// Lets the writer end and waits for it.
    fn endWriter(self: *Shell) void {
        self.mutex.lockUncancelable(self.io);
        self.closing = true;
        self.input_ready.broadcast(self.io);
        self.mutex.unlock(self.io);
        self.writer.join();
    }

    fn watch(self: *Shell) void {
        self.pty.wait();
        // what the terminal still draws of the shell's last output
        self.io.sleep(.fromMilliseconds(100), .awake) catch {};
        // no resize after this; hanging up waits for the reader, which takes the lock
        self.mutex.lockUncancelable(self.io);
        self.hung_up = true;
        self.mutex.unlock(self.io);
        self.pty.hangUp();
        if (self.pty.host() == .server) self.end();
    }

    fn wakeUp(self: *Shell) void {
        if (self.wake) |w| w.func(w.ctx);
    }
};

/// What shells start with: the `io` their threads lock with, and the
/// environment variables are added to (none: no variables are added).
pub const Base = struct { io: Io, environ: ?*const std.process.Environ.Map = null };

/// The starter of shells on `base`, which outlives them.
pub fn starter(base: *const Base) Pty.Starter {
    return .{ .ctx = @constCast(base), .start = start };
}

fn start(ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Pty.Var, on: Pty.On, wake: ?Wake) Pty.Started {
    return .of(open(ctx, gpa, command_line, cwd, env, on, wake));
}

fn open(ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Pty.Var, on: Pty.On, wake: ?Wake) Pty.StartError!Pty {
    const base: *const Base = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
    const environment: ?rstd.pty.Env = if (env.len == 0) null else .{ .base = base.environ orelse return error.CannotStart, .changes = env };
    const self = try gpa.create(Shell);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = base.io, .pty = undefined, .wake = wake };
    self.changed.ctx = self;
    self.pty = SystemPty.openWith(.{ .columns = on.size.columns, .rows = on.size.rows }, .{
        .host = on.host,
        .shared = .{ .io = self.io, .screen = on.screen, .lock = &self.screen_lock, .changed = &self.changed },
    }) catch return error.CannotStart;
    const shared = self.pty.host() == .server;
    errdefer self.pty.close();
    self.pty.spawn(gpa, command_line, if (cwd.len == 0) null else cwd, environment) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.CannotStart,
    };
    self.writer = std.Thread.spawn(.{}, Shell.writeInput, .{self}) catch return error.CannotStart;
    errdefer self.endWriter();
    if (!shared) self.reader = std.Thread.spawn(.{}, Shell.read, .{self}) catch return error.CannotStart;
    self.watcher = std.Thread.spawn(.{}, Shell.watch, .{self}) catch {
        // the reader ends with the output
        self.pty.kill();
        self.pty.hangUp();
        if (self.reader) |t| t.join();
        return error.CannotStart;
    };
    return .{ .ctx = self, .vtable = &vtable, .lock = if (shared) .{ .io = self.io, .mutex = &self.screen_lock } else null };
}

const vtable: Pty.VTable = .{ .take = take, .write = write, .resize = resize, .exitCode = exitCode, .kill = kill, .close = close };

fn shellOf(ctx: *anyopaque) *Shell {
    return @ptrCast(@alignCast(ctx));
}

fn take(ctx: *anyopaque, gpa: Allocator, out: *std.ArrayList(u8)) bool {
    const self = shellOf(ctx);
    // a change from here on is told of anew
    _ = self.changed.take();
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    out.appendSlice(gpa, self.output.items) catch return false;
    self.output.clearRetainingCapacity();
    return true;
}

fn write(ctx: *anyopaque, bytes: []const u8) bool {
    const self = shellOf(ctx);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    if (self.closing) return true;
    self.input.appendSlice(self.gpa, bytes) catch return false;
    self.input_ready.signal(self.io);
    return true;
}

fn resize(ctx: *anyopaque, size: Pty.Size) void {
    const self = shellOf(ctx);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    if (!self.hung_up) self.pty.resize(.{ .columns = size.columns, .rows = size.rows });
}

fn exitCode(ctx: *anyopaque) ?u32 {
    const self = shellOf(ctx);
    self.mutex.lockUncancelable(self.io);
    const done = self.ended and self.output.items.len == 0;
    self.mutex.unlock(self.io);
    if (!done) return null;
    return self.pty.exitCode();
}

fn kill(ctx: *anyopaque) void {
    shellOf(ctx).pty.kill();
}

fn close(ctx: *anyopaque) void {
    const self = shellOf(ctx);
    // ending the shell lets the watcher hang up, and the output ends
    self.pty.kill();
    self.watcher.join();
    // a write held up fails once the terminal is hung up
    self.endWriter();
    if (self.reader) |t| t.join();
    self.pty.close();
    self.output.deinit(self.gpa);
    self.input.deinit(self.gpa);
    self.gpa.destroy(self);
}
