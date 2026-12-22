//! The Terminal view's shells as the window starts them (#297): each in a
//! pseudo console of its own (`rstd.windows.pseudoconsole`), in a job that
//! ends it and what it started when the tab is closed. A thread reads the
//! console's output; another waits for the shell to end, then closes the
//! console, which ends the output once the last of it is read.
const std = @import("std");
const rstd = @import("rstd");
const ide = @import("../ide/__root__.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Pty = ide.terminal.Pty;
const Wake = ide.terminal.Wake;
const pc = rstd.windows.pseudoconsole;
const kernel32 = rstd.win32.kernel32;
const Job = rstd.windows.job.Job;

// cspell:ignore Uncancelable

const Shell = struct {
    gpa: Allocator,
    io: Io,
    console: pc.PseudoConsole,
    process: pc.Process,
    job: Job,
    wake: ?Wake,
    reader: std.Thread = undefined,
    watcher: std.Thread = undefined,
    mutex: Io.Mutex = .init,
    /// Under `mutex`.
    output: std.ArrayList(u8) = .empty,
    /// Set by the reader when the output ended; under `mutex`.
    ended: bool = false,
    /// Set by the watcher once it closed the console; under `mutex`.
    console_closed: bool = false,

    fn read(self: *Shell) void {
        var buf: [8192]u8 = undefined;
        while (true) {
            var n: u32 = 0;
            if (kernel32.ReadFile(self.console.output, &buf, buf.len, &n, null) == 0 or n == 0) break;
            self.mutex.lockUncancelable(self.io);
            const kept = self.output.appendSlice(self.gpa, buf[0..n]);
            self.mutex.unlock(self.io);
            kept catch break;
            self.wakeUp();
        }
        self.mutex.lockUncancelable(self.io);
        self.ended = true;
        self.mutex.unlock(self.io);
        self.wakeUp();
    }

    fn watch(self: *Shell) void {
        _ = kernel32.WaitForSingleObject(self.process.handle, std.math.maxInt(u32));
        // what the console still draws of the shell's last output
        self.io.sleep(.fromMilliseconds(100), .awake) catch {};
        // no resize after this; closing waits for the reader, which takes the lock
        self.mutex.lockUncancelable(self.io);
        self.console_closed = true;
        self.mutex.unlock(self.io);
        kernel32.ClosePseudoConsole(self.console.handle);
    }

    fn wakeUp(self: *Shell) void {
        if (self.wake) |w| w.func(w.ctx);
    }
};

/// The starter of shells whose threads lock with `io`, which outlives them.
pub fn starter(io: *const Io) Pty.Starter {
    return .{ .ctx = @constCast(io), .start = start };
}

fn start(ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, size: Pty.Size, wake: ?Wake) Pty.StartError!Pty {
    const io_ptr: *const Io = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
    const job = Job.create() catch return error.CannotStart;
    errdefer job.close();
    const console = pc.PseudoConsole.create(.{ .columns = size.columns, .rows = size.rows }) catch return error.CannotStart;
    var console_open = true;
    errdefer if (console_open) console.close();
    const process = console.spawn(gpa, command_line, if (cwd.len == 0) null else cwd, job) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.CannotStart,
    };
    errdefer {
        process.kill();
        process.close();
    }
    const self = try gpa.create(Shell);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = io_ptr.*, .console = console, .process = process, .job = job, .wake = wake };
    self.reader = std.Thread.spawn(.{}, Shell.read, .{self}) catch return error.CannotStart;
    self.watcher = std.Thread.spawn(.{}, Shell.watch, .{self}) catch {
        // the reader ends with the console
        process.kill();
        kernel32.ClosePseudoConsole(console.handle);
        self.reader.join();
        _ = kernel32.CloseHandle(console.input);
        _ = kernel32.CloseHandle(console.output);
        console_open = false;
        return error.CannotStart;
    };
    return .{ .ctx = self, .vtable = &vtable };
}

const vtable: Pty.VTable = .{ .take = take, .write = write, .resize = resize, .exitCode = exitCode, .close = close };

fn shellOf(ctx: *anyopaque) *Shell {
    return @ptrCast(@alignCast(ctx));
}

fn take(ctx: *anyopaque, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
    const self = shellOf(ctx);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    try out.appendSlice(gpa, self.output.items);
    self.output.clearRetainingCapacity();
}

fn write(ctx: *anyopaque, bytes: []const u8) void {
    const self = shellOf(ctx);
    var rest = bytes;
    while (rest.len != 0) {
        var n: u32 = 0;
        const chunk: u32 = @intCast(@min(rest.len, 1 << 16));
        if (kernel32.WriteFile(self.console.input, rest.ptr, chunk, &n, null) == 0 or n == 0) return;
        rest = rest[n..];
    }
}

fn resize(ctx: *anyopaque, size: Pty.Size) void {
    const self = shellOf(ctx);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    if (!self.console_closed) self.console.resize(.{ .columns = size.columns, .rows = size.rows });
}

fn exitCode(ctx: *anyopaque) ?u32 {
    const self = shellOf(ctx);
    self.mutex.lockUncancelable(self.io);
    const done = self.ended and self.output.items.len == 0;
    self.mutex.unlock(self.io);
    if (!done) return null;
    return self.process.exitCode();
}

fn close(ctx: *anyopaque) void {
    const self = shellOf(ctx);
    // ending the job ends the shell, then the watcher closes the console and the output ends
    self.job.terminate(1);
    self.watcher.join();
    self.reader.join();
    self.job.close();
    _ = kernel32.CloseHandle(self.console.input);
    _ = kernel32.CloseHandle(self.console.output);
    self.process.close();
    self.output.deinit(self.gpa);
    self.gpa.destroy(self);
}

test {
    _ = @import("_test/terminal_pty.zig");
}
