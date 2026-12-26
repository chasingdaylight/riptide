//! For the tests: a frame's state taken over by a new one, as a reload that
//! changes a layout does it (#787), by way of the text.

const std = @import("std");
const frame_form = @import("../frame.zig");
const panels = @import("../../../ui/panels/__root__.zig");
const running = @import("../running.zig");
const settled = @import("../settled.zig");
const tabs = @import("../tabs.zig");
const texts = @import("../texts.zig");
const whole = @import("../whole.zig");
const written = @import("../written.zig");
const Fixture = @import("../../_test/frame.zig").Fixture;
const Frame = @import("../../Frame.zig");
const Places = @import("../places.zig");

const testing = std.testing;

/// Makes `new` of what `old` keeps, and ends `old`. `start` gives the new
/// frame what the window does before. Where it fails `old` goes on, and
/// `new` is not there.
pub fn over(old: *Fixture, new: *Fixture, start: ?*const fn (new: *Frame, old: *const Frame) void) !void {
    try testing.expectEqual(null, settled.waitsUntil(&old.frame));
    var kept: std.heap.ArenaAllocator = .init(testing.allocator);
    defer kept.deinit();
    const arena = kept.allocator();
    var before: whole.Whole = .{};
    {
        var gone: std.heap.ArenaAllocator = .init(testing.allocator);
        defer gone.deinit();
        const w = try whole.write(gone.allocator(), &old.frame);
        try make(&w, old, new, start);
        const parts = try arena.alloc(whole.Part, w.parts.len);
        for (parts, w.parts) |*to, p| to.* = .{ .name = p.name, .text = try arena.dupeSentinel(u8, p.text, 0) };
        before = .{ .parts = parts, .handles = try ownHandles(arena, w.handles) };
    }
    running.letGo(&old.frame);
    old.deinit();
    // the text and the old frame are gone, and nothing of the new one points there
    try expectSame(arena, &before, &try whole.write(arena, &new.frame));
}

fn ownHandles(arena: std.mem.Allocator, h: running.Handles) !running.Handles {
    var out = h;
    out.processes = try arena.dupe(@TypeOf(h.processes[0]), h.processes);
    out.terminals = try arena.dupe(running.Terminal, h.terminals);
    out.endpoints = try arena.dupe(@TypeOf(h.endpoints[0]), h.endpoints);
    return out;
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

/// The two say the same, part by part, and hand over the same.
fn expectSame(arena: std.mem.Allocator, a: *const whole.Whole, b: *const whole.Whole) !void {
    try testing.expectEqual(a.parts.len, b.parts.len);
    try testing.expectEqualStrings(a.settings() orelse "", b.settings() orelse "none");
    const T = struct { panels.Saved, texts.Documents, whole.Checks, texts.Designs, tabs.Tabs, frame_form, Places };
    const types = @typeInfo(T).@"struct".field_types ++ @typeInfo(running).@"struct".field_types;
    inline for (types, 1..) |Form, i| {
        errdefer std.debug.print("the {s} are not the same\n", .{a.parts[i].name});
        try testing.expectEqualDeep(try written.read(Form, arena, a.parts[i].text), try written.read(Form, arena, b.parts[i].text));
    }
    try testing.expectEqualSlices(*@import("../../../project/Process.zig"), a.handles.processes, b.handles.processes);
    try testing.expectEqual(a.handles.terminals.len, b.handles.terminals.len);
    for (a.handles.terminals, b.handles.terminals) |x, y| try testing.expectEqual(x.screen, y.screen);
    try testing.expectEqual(a.handles.endpoints.len, b.handles.endpoints.len);
    try testing.expectEqual(a.handles.engine != null, b.handles.engine != null);
}
