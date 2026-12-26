//! A search of the stopped program's memory for the Memory view (#872), on
//! a thread of its own (`debug.engine.find`), so that the window goes on.
//! The thread touches `progress`, `result` and `done` alone; the rest is
//! read once it is joined.

const std = @import("std");
const engine = @import("../../../debug/engine/__root__.zig");

const Allocator = std.mem.Allocator;
const Ctrl = engine.Ctrl;
const find = engine.find;

const Search = @This();

pub const Result = union(enum) {
    found: find.Found,
    not_found,
    canceled,
    out_of_memory,
};

gpa: Allocator,
ctrl: *Ctrl,
process: engine.Handle,
/// The Memory tab that asked.
tab: u64,
/// The needle is the search's own.
params: find.Params,
progress: find.Progress = .{},
result: Result = .not_found,
done: std.atomic.Value(bool) = .init(false),
thread: std.Thread = undefined,

/// Starts looking for `params` in the memory of `process`.
pub fn start(gpa: Allocator, ctrl: *Ctrl, process: engine.Handle, tab: u64, params: find.Params) (Allocator.Error || std.Thread.SpawnError)!*Search {
    const self = try gpa.create(Search);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .ctrl = ctrl, .process = process, .tab = tab, .params = params };
    self.params.needle = try gpa.dupe(u8, params.needle);
    errdefer gpa.free(self.params.needle);
    self.thread = try std.Thread.spawn(.{}, run, .{self});
    return self;
}

fn run(self: *Search) void {
    const found = find.find(self.gpa, .{ .ctx = self, .next = next, .read = read }, self.params, &self.progress);
    self.result = if (found) |f|
        if (f) |x| .{ .found = x } else if (self.progress.cancel.load(.monotonic)) .canceled else .not_found
    else |err| switch (err) {
        error.OutOfMemory => .out_of_memory,
    };
    self.done.store(true, .release);
}

fn next(ctx: *anyopaque, vaddr: u64) ?find.Range {
    const self: *Search = @ptrCast(@alignCast(ctx));
    return self.ctrl.nextReadable(self.process, vaddr);
}

fn read(ctx: *anyopaque, vaddr: u64, dst: []u8) u64 {
    const self: *Search = @ptrCast(@alignCast(ctx));
    return self.ctrl.read(self.process, vaddr, dst);
}

pub fn finished(self: *const Search) bool {
    return self.done.load(.acquire);
}

/// The search ends soon, with nothing found.
pub fn cancel(self: *Search) void {
    self.progress.cancel.store(true, .monotonic);
}

/// Waits for the end and frees the search; `cancel` first to end it now.
pub fn finish(self: *Search) Result {
    self.thread.join();
    const result = self.result;
    self.gpa.free(self.params.needle);
    self.gpa.destroy(self);
    return result;
}
