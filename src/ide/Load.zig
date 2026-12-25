//! A file read and made a buffer on a thread of its own, so that a large
//! file does not stop the window. The thread touches `result` and `done`
//! alone; the thread that started the load reads the result only after
//! joining it, as `src/syntax/Job.zig` does.

const std = @import("std");
const text = @import("rstd").text;
const documents = @import("documents.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const OpenError = documents.OpenError;

const Load = @This();

gpa: Allocator,
io: Io,
path: []u8,
result: Result = .{ .unread = .cannot_read },
done: std.atomic.Value(bool) = .init(false),
thread: std.Thread = undefined,

pub const Result = union(enum) { buffer: text.Buffer, unread: documents.Unread };

/// Starts reading `path`; `gpa` must be one that two threads may use at
/// once.
pub fn start(gpa: Allocator, io: Io, path: []const u8) (Allocator.Error || std.Thread.SpawnError)!*Load {
    const self = try gpa.create(Load);
    errdefer gpa.destroy(self);
    const own = try gpa.dupe(u8, path);
    errdefer gpa.free(own);
    self.* = .{ .gpa = gpa, .io = io, .path = own };
    self.thread = try std.Thread.spawn(.{}, run, .{self});
    return self;
}

fn run(self: *Load) void {
    self.result = if (read(self.gpa, self.io, self.path)) |b| .{ .buffer = b } else |err| .{ .unread = .of(err) };
    self.done.store(true, .release);
}

/// The buffer of the file `path`.
pub fn read(gpa: Allocator, io: Io, path: []const u8) OpenError!text.Buffer {
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(documents.max_bytes)) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.FileNotFound => error.FileNotFound,
        error.StreamTooLong => error.FileTooBig,
        else => error.CannotRead,
    };
    return text.Buffer.initFile(gpa, bytes);
}

/// Whether the read is over, so that `finish` does not wait.
pub fn finished(self: *const Load) bool {
    return self.done.load(.acquire);
}

/// What a finished load gives: its path, which the caller frees, and the
/// buffer read or why there is none.
pub const Done = struct { path: []u8, result: Result };

/// Waits for the read, frees the load and gives what it read.
pub fn finish(self: *Load) Done {
    self.thread.join();
    const done: Done = .{ .path = self.path, .result = self.result };
    self.gpa.destroy(self);
    return done;
}
