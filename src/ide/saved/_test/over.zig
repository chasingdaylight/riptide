//! For the tests: a frame's state taken over by a new one, as a reload that
//! changes a layout does it (#787), by way of the text.

const std = @import("std");
const running = @import("../running.zig");
const settled = @import("../settled.zig");
const whole = @import("../whole.zig");
const Fixture = @import("../../_test/frame.zig").Fixture;
const Frame = @import("../../Frame.zig");
const Process = @import("../../../project/Process.zig");

const testing = std.testing;

/// Makes `new` of what `old` keeps, and ends `old`. `start` gives the new
/// frame what the window does before. Where it fails `old` goes on, and
/// `new` is not there.
pub fn over(old: *Fixture, new: *Fixture, start: ?*const fn (new: *Frame, old: *const Frame) void) !void {
    try testing.expectEqual(null, settled.waitsUntil(&old.frame));
    {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const w = try whole.write(arena.allocator(), &old.frame);
        try make(&w, old, new, start);
        // what runs is known to the new one as to the old
        errdefer new.deinit();
        errdefer running.letGo(&new.frame);
        var before: running.Giver = .{ .arena = arena.allocator() };
        var after: running.Giver = .{ .arena = arena.allocator() };
        try testing.expectEqualDeep(try running.take(&old.frame, &before), try running.take(&new.frame, &after));
        try testing.expectEqualSlices(*Process, before.processes.items, after.processes.items);
        try testing.expectEqual(before.terminals.items.len, after.terminals.items.len);
        for (before.terminals.items, after.terminals.items) |a, b| try testing.expectEqual(a.screen, b.screen);
        try testing.expectEqual(before.endpoints.items.len, after.endpoints.items.len);
        try testing.expectEqual(before.engine != null, after.engine != null);
    }
    // the text is gone, so nothing of the new frame may point into it
    running.letGo(&old.frame);
    old.deinit();
}

/// `new` made of `w`, which `old` wrote.
pub fn make(w: *const whole.Whole, old: *const Fixture, new: *Fixture, start: ?*const fn (new: *Frame, old: *const Frame) void) !void {
    try new.initUser(testing.allocator, w.settings());
    errdefer new.deinit();
    errdefer running.letGo(&new.frame);
    new.h.size = old.h.size;
    new.frame.io = old.frame.io;
    if (start) |f| f(&new.frame, &old.frame);
    var at: []const u8 = "";
    try whole.put(w, testing.io, &new.frame, &at);
}
