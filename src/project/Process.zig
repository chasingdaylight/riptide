//! A child process run on a thread of its own, without a console window:
//! the thread starts it, reads its standard output and error as they come
//! and waits for it to end. The two threads share `output` and `end`, under
//! `mutex`, and `stop_asked`, which is atomic; the thread that started the
//! process takes the output with `take`, while the process runs, and
//! nothing else of the job's. The thread calls `wake` after each piece of
//! output and at the end, for the interface to take it.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Child = std.process.Child;

const Process = @This();

/// How the process ended.
pub const End = union(enum) {
    exited: u8,
    /// Ended by a signal or another way that gives no exit code.
    killed,
    /// Ended by `stop`.
    stopped,
    /// It could not be started: why.
    failed: std.process.SpawnError,
};

/// Calls from the job's thread, for the interface.
pub const Wake = struct {
    ctx: ?*anyopaque = null,
    func: *const fn (ctx: ?*anyopaque) void,
};

/// What ends a process with the processes it started (a job object on
/// Windows), given by the window, since it is the platform's. The process
/// starts suspended; `adopt` takes it in and lets it go on, and `kill`
/// ends it and those it started.
pub const Group = struct {
    ctx: ?*anyopaque = null,
    adopt: *const fn (ctx: ?*anyopaque, child: *Child) ?*anyopaque,
    kill: *const fn (ctx: ?*anyopaque, group: *anyopaque) void,
    release: *const fn (ctx: ?*anyopaque, group: *anyopaque) void,
};

gpa: Allocator,
io: Io,
arena: std.heap.ArenaAllocator,
argv: []const []const u8,
cwd: []const u8,
wake: ?Wake,
group: ?Group,
thread: std.Thread = undefined,
stop_asked: std.atomic.Value(bool) = .init(false),
mutex: Io.Mutex = .init,
/// Under `mutex`.
output: std.ArrayList(u8) = .empty,
end: ?End = null,

pub const Options = struct {
    /// The folder it runs in; empty for the working folder.
    cwd: []const u8 = "",
    wake: ?Wake = null,
    group: ?Group = null,
};

/// Starts `argv` on a thread of its own; the job copies what it is given.
pub fn start(gpa: Allocator, io: Io, argv: []const []const u8, options: Options) (Allocator.Error || std.Thread.SpawnError)!*Process {
    const self = try gpa.create(Process);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = io, .arena = .init(gpa), .argv = &.{}, .cwd = "", .wake = options.wake, .group = options.group };
    errdefer self.arena.deinit();
    const a = self.arena.allocator();
    const copy = try a.alloc([]const u8, argv.len);
    for (argv, copy) |s, *d| d.* = try a.dupe(u8, s);
    self.argv = copy;
    self.cwd = try a.dupe(u8, options.cwd);
    self.thread = try std.Thread.spawn(.{}, run, .{self});
    return self;
}

/// Asks the process to stop; `finish` waits for it.
pub fn stop(self: *Process) void {
    self.stop_asked.store(true, .release);
}

/// Moves the output that came since the last call to the end of `out`;
/// how the process ended, null while it runs.
pub fn take(self: *Process, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!?End {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    try out.appendSlice(gpa, self.output.items);
    self.output.clearRetainingCapacity();
    return self.end;
}

/// Stops the process if it runs, waits for the thread and frees the job.
pub fn finish(self: *Process) void {
    self.stop();
    self.thread.join();
    const gpa = self.gpa;
    self.output.deinit(gpa);
    self.arena.deinit();
    gpa.destroy(self);
}

fn run(self: *Process) void {
    const end = self.runChild();
    self.mutex.lockUncancelable(self.io);
    self.end = end;
    self.mutex.unlock(self.io);
    self.callWake();
}

fn callWake(self: *Process) void {
    if (self.wake) |w| w.func(w.ctx);
}

fn runChild(self: *Process) End {
    const io = self.io;
    var child = std.process.spawn(io, .{
        .argv = self.argv,
        .cwd = if (self.cwd.len == 0) .inherit else .{ .path = self.cwd },
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
        .create_no_window = true,
        .start_suspended = self.group != null,
    }) catch |err| return .{ .failed = err };
    const group = if (self.group) |g| g.adopt(g.ctx, &child) else null;
    defer if (group) |h| if (self.group) |g| g.release(g.ctx, h);
    // zwanzig-disable-next-line optional-unwrap -- spawn made both pipes, as asked
    const files = [_]Io.File{ child.stdout.?, child.stderr.? };
    var streams: Io.File.MultiReader.Buffer(2) = undefined;
    var reader: Io.File.MultiReader = undefined;
    reader.init(self.gpa, io, streams.toStreams(), &files);
    var stopped = false;
    while (true) {
        if (self.stop_asked.load(.acquire)) {
            stopped = true;
            break;
        }
        reader.fill(256, .{ .duration = .{ .raw = .fromMilliseconds(100), .clock = .awake } }) catch |err| switch (err) {
            error.Timeout => continue,
            else => break,
        };
        self.keep(&reader) catch break;
    }
    self.keep(&reader) catch {};
    reader.deinit();
    if (stopped) {
        if (group) |h| if (self.group) |g| g.kill(g.ctx, h);
        child.kill(io);
        return .stopped;
    }
    const term = child.wait(io) catch return .killed;
    return switch (term) {
        .exited => |code| .{ .exited = code },
        else => .killed,
    };
}

/// Moves what the reader holds to `output`, and wakes the interface.
fn keep(self: *Process, reader: *Io.File.MultiReader) Allocator.Error!void {
    var any = false;
    self.mutex.lockUncancelable(self.io);
    for (0..2) |i| {
        const r = reader.reader(i);
        const bytes = r.buffered();
        if (bytes.len == 0) continue;
        self.output.appendSlice(self.gpa, bytes) catch |err| {
            self.mutex.unlock(self.io);
            return err;
        };
        r.toss(bytes.len);
        any = true;
    }
    self.mutex.unlock(self.io);
    if (any) self.callWake();
}
