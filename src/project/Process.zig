//! A child process run on a thread of its own, without a console window:
//! the thread starts it, reads its standard output and error as they come
//! and waits for it to end; when it takes input, a second thread writes
//! what is given for it, so that a process that does not read holds up
//! neither the interface nor the reading. The threads share `output`,
//! `errors`, `input` and `end`, under `mutex`, and `stop_asked`, which is
//! atomic; the thread that started the process gives input with `write`
//! and takes the output with `take`, and nothing else of the job's. The
//! reading thread calls `wake` after each piece of output and at the end,
//! for the interface to take it.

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
    /// It could not be started: the error's name, since an error's number
    /// is another one in a program compiled apart.
    failed: []const u8,
};

/// Calls from the job's thread, for the interface.
pub const Wake = struct {
    ctx: ?*anyopaque = null,
    func: *const fn (ctx: ?*anyopaque) void,
};

/// What ends a process with the processes it started (a job object on
/// Windows), given by the window, since it is the platform's. The process
/// starts suspended; `adopt` takes it in and lets it go on, and `kill`
/// ends it and those it started. `spawn`, where there is one, starts a
/// process whose standard output and error are one pipe, its `stdout`, so
/// that they come in the order they are written; `std` cannot.
pub const Group = struct {
    ctx: ?*anyopaque = null,
    spawn: ?*const fn (ctx: ?*anyopaque, gpa: Allocator, io: Io, options: std.process.SpawnOptions) std.process.SpawnError!Child = null,
    adopt: *const fn (ctx: ?*anyopaque, child: *Child) ?*anyopaque,
    kill: *const fn (ctx: ?*anyopaque, group: *anyopaque) void,
    release: *const fn (ctx: ?*anyopaque, group: *anyopaque) void,
};

/// What runs the threads of a process, given by the window: they last as
/// long as the process, so their code is the window's and not the
/// interface's, which may be loaded again meanwhile (#783). `begin` calls
/// `Process.begin` after setting the job's `io` and `group` to its own;
/// false when no thread could be had.
pub const Runner = struct {
    ctx: ?*anyopaque = null,
    begin: *const fn (ctx: ?*anyopaque, process: *Process) bool,
};

gpa: Allocator,
io: Io,
arena: std.heap.ArenaAllocator,
argv: []const []const u8,
cwd: []const u8,
env: ?[]const Variable,
wake: ?Wake,
group: ?Group,
takes_input: bool,
split_errors: bool,
thread: std.Thread = undefined,
stop_asked: std.atomic.Value(bool) = .init(false),
mutex: Io.Mutex = .init,
/// Signaled when there is input to write, and when the process ends.
input_ready: Io.Condition = .init,
/// Under `mutex`.
output: std.ArrayList(u8) = .empty,
/// Standard error, when it is apart; under `mutex`.
errors: std.ArrayList(u8) = .empty,
/// What waits to be written to standard input; under `mutex`.
input: std.ArrayList(u8) = .empty,
/// Set when the process ended or no more input will be written; under `mutex`.
input_closed: bool = false,
end: ?End = null,

/// An environment variable.
pub const Variable = struct { name: []const u8, value: []const u8 };

pub const Options = struct {
    /// The folder it runs in; empty for the working folder.
    cwd: []const u8 = "",
    /// Its whole environment; null for this process's.
    env: ?[]const Variable = null,
    wake: ?Wake = null,
    group: ?Group = null,
    /// Null for a thread of the caller's own code.
    runner: ?Runner = null,
    /// Whether it reads standard input, which `write` gives.
    input: bool = false,
    /// Whether standard error is kept apart, for `takeErrors`, rather than
    /// with standard output; together, they are in order where `group` can
    /// give the process one pipe.
    split_errors: bool = false,
};

/// Starts `argv` on a thread of its own; the job copies what it is given.
pub fn start(gpa: Allocator, io: Io, argv: []const []const u8, options: Options) (Allocator.Error || std.Thread.SpawnError)!*Process {
    const self = try gpa.create(Process);
    errdefer gpa.destroy(self);
    self.* = .{
        .gpa = gpa,
        .io = io,
        .arena = .init(gpa),
        .argv = &.{},
        .cwd = "",
        .env = null,
        .wake = options.wake,
        .group = options.group,
        .takes_input = options.input,
        .split_errors = options.split_errors,
    };
    errdefer self.arena.deinit();
    const a = self.arena.allocator();
    const copy = try a.alloc([]const u8, argv.len);
    for (argv, copy) |s, *d| d.* = try a.dupe(u8, s);
    self.argv = copy;
    self.cwd = try a.dupe(u8, options.cwd);
    if (options.env) |env| {
        const vars = try a.alloc(Variable, env.len);
        for (env, vars) |v, *d| d.* = .{ .name = try a.dupe(u8, v.name), .value = try a.dupe(u8, v.value) };
        self.env = vars;
    }
    if (options.runner) |r| {
        if (!r.begin(r.ctx, self)) return error.SystemResources;
    } else try self.begin();
    return self;
}

/// Starts the job's thread; for a `Runner`, once.
pub fn begin(self: *Process) std.Thread.SpawnError!void {
    self.thread = try std.Thread.spawn(.{}, run, .{self});
}

/// Asks the process to stop; `finish` waits for it.
pub fn stop(self: *Process) void {
    self.stop_asked.store(true, .release);
    self.mutex.lockUncancelable(self.io);
    self.input_ready.broadcast(self.io);
    self.mutex.unlock(self.io);
}

/// Gives `bytes` to the process's standard input, written in order by the
/// job's thread; dropped once the process has ended.
pub fn write(self: *Process, bytes: []const u8) Allocator.Error!void {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    if (self.input_closed) return;
    try self.input.appendSlice(self.gpa, bytes);
    self.input_ready.signal(self.io);
}

/// Closes standard input once what was given is written; what is given
/// after is dropped.
pub fn closeInput(self: *Process) void {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    self.input_closed = true;
    self.input_ready.broadcast(self.io);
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

/// Moves standard error's bytes since the last call to the end of `out`,
/// when it is kept apart.
pub fn takeErrors(self: *Process, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    try out.appendSlice(gpa, self.errors.items);
    self.errors.clearRetainingCapacity();
}

/// Stops the process if it runs, waits for the thread and frees the job.
pub fn finish(self: *Process) void {
    self.stop();
    self.thread.join();
    const gpa = self.gpa;
    self.output.deinit(gpa);
    self.errors.deinit(gpa);
    self.input.deinit(gpa);
    self.arena.deinit();
    gpa.destroy(self);
}

fn run(self: *Process) void {
    const end = self.runChild();
    self.mutex.lockUncancelable(self.io);
    self.end = end;
    self.input_closed = true;
    self.mutex.unlock(self.io);
    self.callWake();
}

fn callWake(self: *Process) void {
    if (self.wake) |w| w.func(w.ctx);
}

fn runChild(self: *Process) End {
    const io = self.io;
    var map: std.process.Environ.Map = .init(self.gpa);
    defer map.deinit();
    if (self.env) |env| for (env) |v| map.put(v.name, v.value) catch return .{ .failed = @errorName(error.OutOfMemory) };
    const options: std.process.SpawnOptions = .{
        .argv = self.argv,
        .cwd = if (self.cwd.len == 0) .inherit else .{ .path = self.cwd },
        .environ_map = if (self.env != null) &map else null,
        .stdin = if (self.takes_input) .pipe else .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
        .create_no_window = true,
        .start_suspended = self.group != null,
    };
    var child = self.spawn(options) catch |err| return .{ .failed = @errorName(err) };
    const group = if (self.group) |g| g.adopt(g.ctx, &child) else null;
    defer if (group) |h| if (self.group) |g| g.release(g.ctx, h);
    // the input's own thread; without one, input is never written
    const writer: ?std.Thread = if (child.stdin) |f| std.Thread.spawn(.{}, writeInput, .{ self, f }) catch null else null;
    // the writer closes standard input, so that ending the child leaves it be
    if (writer != null) child.stdin = null;
    // one of them where they are together
    var files: [2]Io.File = undefined;
    var count: usize = 0;
    for ([_]?Io.File{ child.stdout, child.stderr }) |file| if (file) |f| {
        files[count] = f;
        count += 1;
    };
    var both: Io.File.MultiReader.Buffer(2) = undefined;
    var one: Io.File.MultiReader.Buffer(1) = undefined;
    var reader: Io.File.MultiReader = undefined;
    reader.init(self.gpa, io, if (count == 2) both.toStreams() else one.toStreams(), files[0..count]);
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
        self.keep(&reader, count) catch break;
    }
    // ended first: letting go of reads still waiting waits for one of them
    // to finish (std 0.17.1 on Windows), which a live process may never do
    if (stopped) {
        if (group) |h| if (self.group) |g| g.kill(g.ctx, h);
        child.kill(io);
    }
    self.keep(&reader, count) catch {};
    reader.deinit();
    if (stopped) {
        self.endInput(writer);
        return .stopped;
    }
    self.endInput(writer);
    const term = child.wait(io) catch return .killed;
    return switch (term) {
        .exited => |code| .{ .exited = code },
        else => .killed,
    };
}

/// Starts the process, its output and error output one pipe where they are
/// shown together and the group can.
fn spawn(self: *Process, options: std.process.SpawnOptions) std.process.SpawnError!Child {
    if (!self.split_errors) if (self.group) |g| if (g.spawn) |f| return f(g.ctx, self.gpa, self.io, options);
    return std.process.spawn(self.io, options);
}

/// Lets the input's thread end, once the process has, and waits for it.
fn endInput(self: *Process, writer: ?std.Thread) void {
    self.mutex.lockUncancelable(self.io);
    self.input_closed = true;
    self.input_ready.broadcast(self.io);
    self.mutex.unlock(self.io);
    if (writer) |w| w.join();
}

/// Writes the input as it is given, until the process ends or stops
/// reading, then closes standard input.
fn writeInput(self: *Process, file: Io.File) void {
    defer file.close(self.io);
    var chunk: std.ArrayList(u8) = .empty;
    defer chunk.deinit(self.gpa);
    while (true) {
        self.mutex.lockUncancelable(self.io);
        while (self.input.items.len == 0 and !self.input_closed and !self.stop_asked.load(.acquire)) {
            self.input_ready.waitUncancelable(self.io, &self.mutex);
        }
        if (self.input.items.len == 0 or self.stop_asked.load(.acquire)) {
            self.mutex.unlock(self.io);
            return;
        }
        // the bytes change hands, and are written without the lock
        std.mem.swap(std.ArrayList(u8), &chunk, &self.input);
        self.mutex.unlock(self.io);
        file.writeStreamingAll(self.io, chunk.items) catch return;
        chunk.clearRetainingCapacity();
    }
}

/// Moves what the reader holds of its `count` files to `output`, and
/// `errors` when standard error is apart, and wakes the interface.
fn keep(self: *Process, reader: *Io.File.MultiReader, count: usize) Allocator.Error!void {
    var any = false;
    self.mutex.lockUncancelable(self.io);
    for (0..count) |i| {
        const r = reader.reader(i);
        const bytes = r.buffered();
        if (bytes.len == 0) continue;
        const to = if (i == 1 and self.split_errors) &self.errors else &self.output;
        to.appendSlice(self.gpa, bytes) catch |err| {
            self.mutex.unlock(self.io);
            return err;
        };
        r.toss(bytes.len);
        any = true;
    }
    self.mutex.unlock(self.io);
    if (any) self.callWake();
}
