//! The requests a client made of a server that wait for their answers, and
//! the answers come, each with its result in its own arena until taken.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Value = std.json.Value;

const Requests = @This();

/// An answer to a request, its result in its own arena.
pub const Answer = struct {
    arena: std.heap.ArenaAllocator,
    /// Null for none, or for an error.
    result: Value,
    /// The server answered with an error.
    failed: bool,

    pub fn deinit(self: *Answer) void {
        self.arena.deinit();
    }
};

const Pending = struct { id: i64, answer: ?Answer = null };

list: std.ArrayList(Pending) = .empty,
/// Counts the answers come.
answered: u64 = 0,

pub fn deinit(self: *Requests, gpa: Allocator) void {
    for (self.list.items) |*p| if (p.answer) |*a| a.deinit();
    self.list.deinit(gpa);
}

/// Waits for the answer to request `id`.
pub fn add(self: *Requests, gpa: Allocator, id: i64) Allocator.Error!void {
    try self.list.append(gpa, .{ .id = id });
}

/// Keeps the answer to request `id`, whose arena it takes; false when no
/// request of that ID waits, the arena left to the caller.
pub fn answer(self: *Requests, id: i64, a: Answer) bool {
    for (self.list.items) |*p| if (p.id == id and p.answer == null) {
        p.answer = a;
        self.answered += 1;
        return true;
    };
    return false;
}

/// The answer to request `id`, once it came; the caller owns it.
pub fn take(self: *Requests, id: i64) ?Answer {
    for (self.list.items, 0..) |p, i| if (p.id == id) {
        const a = p.answer orelse return null;
        _ = self.list.swapRemove(i);
        return a;
    };
    return null;
}

/// Forgets request `id`, and its answer; whether it still waited for one.
pub fn drop(self: *Requests, id: i64) bool {
    for (self.list.items, 0..) |*p, i| if (p.id == id) {
        const waiting = p.answer == null;
        if (p.answer) |*a| a.deinit();
        _ = self.list.swapRemove(i);
        return waiting;
    };
    return false;
}

/// Whether request `id` waits for its answer, or holds one not taken.
pub fn has(self: *const Requests, id: i64) bool {
    for (self.list.items) |p| if (p.id == id) return true;
    return false;
}
