//! A process of a run of the tests (#336) with its messages read as they
//! come, and what it writes to standard error kept apart.

const std = @import("std");
const binary = @import("binary.zig");
const zig_protocol = @import("../zig_protocol.zig");
const Process = @import("../Process.zig");
const TestRun = @import("../TestRun.zig");

const Allocator = std.mem.Allocator;

const Channel = @This();

process: *Process,
bytes: std.ArrayList(u8) = .empty,
read: usize = 0,
errors: std.ArrayList(u8) = .empty,
end: ?Process.End = null,
/// The test whose results came last, until the next starts: what the
/// binary writes to standard error alone meanwhile is its, come late.
late: ?usize = null,
/// When the test that runs is to have ended; `next` gives null after it,
/// with `timed_out` set.
deadline: ?std.Io.Clock.Timestamp = null,
timed_out: bool = false,

pub fn deinit(self: *Channel, gpa: Allocator) void {
    self.process.finish();
    self.bytes.deinit(gpa);
    self.errors.deinit(gpa);
}

/// The next whole message; null when the process ended without one.
pub fn next(self: *Channel, run: *TestRun) Allocator.Error!?zig_protocol.Message {
    while (true) {
        if (zig_protocol.next(self.bytes.items[self.read..])) |n| {
            self.read += n.len;
            return n.message;
        }
        if (self.end != null or run.stopping()) return null;
        if (!run.waitPending(self.deadline)) {
            self.timed_out = true;
            return null;
        }
        // the bytes before `read` are let go of between messages
        if (self.read != 0) {
            const rest = self.bytes.items.len - self.read;
            @memmove(self.bytes.items[0..rest], self.bytes.items[self.read..]);
            self.bytes.shrinkRetainingCapacity(rest);
            self.read = 0;
        }
        const before = self.bytes.items.len;
        self.end = try self.process.take(run.gpa, &self.bytes);
        try self.process.takeErrors(run.gpa, &self.errors);
        // standard error that came with a message may be the next test's
        if (self.late) |i| if (self.bytes.items.len == before and self.errors.items.len != 0) {
            try binary.appendOutput(run, i, self.errors.items);
            self.errors.clearRetainingCapacity();
        };
    }
}

pub fn send(self: *Channel, message: []const u8) Allocator.Error!void {
    try self.process.write(message);
}
