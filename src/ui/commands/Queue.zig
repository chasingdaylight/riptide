//! The commands asked for and not yet run, in order, each a name and its
//! parameters; the program runs them after the frame that asked for them.
//! The queue keeps its own copies of their strings until it is empty.
//!
//! After `RD_Cmd`, `RD_CmdList`, `rd_cmd_list_push_new` and `rd_push_cmd`
//! (`src/raddbg/raddbg_core.h`, `raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const Regs = @import("Regs.zig");

const Allocator = std.mem.Allocator;

const Queue = @This();

/// `RD_Cmd`
pub const Cmd = struct {
    name: []const u8,
    regs: Regs = .{},
};

gpa: Allocator,
arena: std.heap.ArenaAllocator,
items: std.ArrayList(Cmd) = .empty,
/// The next to run.
head: usize = 0,

pub fn init(gpa: Allocator) Queue {
    return .{ .gpa = gpa, .arena = .init(gpa) };
}

pub fn deinit(self: *Queue) void {
    self.items.deinit(self.gpa);
    self.arena.deinit();
}

/// Queues `name` with `regs` (`rd_push_cmd`).
pub fn push(self: *Queue, name: []const u8, regs: Regs) Allocator.Error!void {
    try self.items.append(self.gpa, try self.copy(name, regs));
}

/// Queues `name` with `regs` to run next, before those already waiting, so
/// that a command run in another's place keeps that one's place.
pub fn pushNext(self: *Queue, name: []const u8, regs: Regs) Allocator.Error!void {
    try self.items.insert(self.gpa, self.head, try self.copy(name, regs));
}

fn copy(self: *Queue, name: []const u8, regs: Regs) Allocator.Error!Cmd {
    const a = self.arena.allocator();
    var r = regs;
    r.string = try a.dupe(u8, regs.string);
    r.cmd_name = try a.dupe(u8, regs.cmd_name);
    if (regs.event) |ev| {
        var e = ev;
        e.string = try a.dupe(u8, ev.string);
        e.paths = &.{};
        r.event = e;
    }
    return .{ .name = try a.dupe(u8, name), .regs = r };
}

/// Whether a command waits to be run.
pub fn pending(self: *const Queue) bool {
    return self.head < self.items.items.len;
}

/// The next command, in the order they were queued, those queued while
/// they run included; null once none is left, and then the strings of
/// those taken go.
pub fn next(self: *Queue) ?Cmd {
    if (self.head < self.items.items.len) {
        defer self.head += 1;
        return self.items.items[self.head];
    }
    self.items.clearRetainingCapacity();
    self.head = 0;
    _ = self.arena.reset(.retain_capacity);
    return null;
}
