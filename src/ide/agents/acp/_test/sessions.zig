//! Tests: an agent's sessions listed and one taken up (#581), with the
//! fake agent: those of the project's folder from all its pages, the last
//! used first; the one chosen in an Agent tab with its title, or its tab
//! shown where it is open; and what is said where there is no list.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const palette_items = @import("../../../palette_items.zig");
const Connection = @import("../Connection.zig");
const sessions = @import("../sessions.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

/// A frame with a project in `root` and the fake agent run with `args`.
fn open(f: *Fixture, a: Allocator, root: []const u8, args: []const u8) !void {
    const gpa = testing.allocator;
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const exe = try std.Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    f.h.size = .{ .x = 900, .y = 700 };
    f.frame.io = testing.io;
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.print("{s}{s}", .{ exe, args }) });
    try f.frame.queue.push("open_project", .{ .string = root });
    for (0..3) |_| try f.step();
}

/// Asks for the sessions, and steps until the agent answered.
fn listed(f: *Fixture, a: Allocator) ![]const @import("../../../../ui/__root__.zig").commands.Item {
    try f.frame.queue.push("continue_agent_session", .{});
    for (0..500) |_| {
        try f.step();
        const asking = &f.frame.acp.asking_sessions;
        if (asking.failed.len != 0) return palette_items.of(&f.frame, a);
        if (asking.conn) |c| if (c.state == .ended or (c.listing orelse return error.NoListing).done) return palette_items.of(&f.frame, a);
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn ready(f: *Fixture) !*Connection {
    for (0..500) |_| {
        try f.step();
        const t = f.frame.acp.tabs.items;
        if (t.len != 0) if (t[0].conn) |c| if (c.state == .ready and !c.session.running) return c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

const Place = struct {
    tmp: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    root: []const u8 = "",

    fn init(self: *Place) !void {
        self.* = .{ .tmp = testing.tmpDir(.{}), .arena = .init(testing.allocator) };
        const a = self.arena.allocator();
        self.root = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try a.print(".zig-cache/tmp/{s}", .{self.tmp.sub_path}), a);
    }

    fn deinit(self: *Place) void {
        self.arena.deinit();
        self.tmp.cleanup();
    }
};

test "ide agents acp sessions: listed the last used first, and one taken up" {
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    const a = place.arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try open(&f, a, place.root, " --sessions");

    const items = try listed(&f, a);
    try testing.expectEqual(3, items.len);
    try testing.expectEqualStrings("Newer\\u{a}work", items[0].name);
    try testing.expectEqualStrings("2026-04-01", items[0].detail);
    try testing.expectEqualStrings("Old work", items[1].name);
    try testing.expectEqualStrings("Session untitled", items[2].name);
    try testing.expectEqualStrings("", items[2].detail);

    // the lister closed, the agent asked is ended
    f.frame.lister.open = false;
    try f.frame.queue.push(items[1].command, .{ .string = items[1].string });
    const c = try ready(&f);
    try testing.expectEqual(0, f.frame.acp.asking_sessions.name.len);
    try testing.expectEqualStrings("fake-session", c.session.id);
    try testing.expectEqualStrings("Old work", c.session.title);
    try testing.expectEqual(2, c.session.messages.items.len);

    // chosen again, its tab is shown and no other made
    try f.frame.queue.push(items[1].command, .{ .string = items[1].string });
    for (0..3) |_| try f.step();
    try testing.expectEqual(1, f.frame.acp.tabs.items.len);
}

test "ide agents acp sessions: what is said without a list" {
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    const a = place.arena.allocator();
    for ([_][2][]const u8{
        .{ "", "does not list" },
        .{ " --sessions --forgetful", "cannot continue" },
        .{ " --sessions --login", "wants a login" },
    }) |x| {
        var f: Fixture = undefined;
        try f.init();
        defer f.deinit();
        try open(&f, a, place.root, x[0]);
        const items = try listed(&f, a);
        try testing.expectEqual(1, items.len);
        try testing.expect(std.mem.find(u8, items[0].name, x[1]) != null);
        // the row does nothing
        f.frame.lister.open = false;
        try f.frame.queue.push(items[0].command, .{ .string = items[0].string });
        for (0..3) |_| try f.step();
        try testing.expectEqual(0, f.frame.acp.tabs.items.len);
        try testing.expectEqual(0, f.frame.acp.asking_sessions.name.len);
    }
}

test "ide agents acp sessions: how long ago one was used" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const now = 1798221845;
    for ([_]struct { i64, []const u8 }{
        .{ -5, "just now" },
        .{ 59, "just now" },
        .{ 60, "1 minute ago" },
        .{ 7199, "1 hour ago" },
        .{ 3 * 86400, "3 days ago" },
        .{ 31 * 86400, "2026-11-24" },
    }) |x| try testing.expectEqualStrings(x[1], try sessions.age(a, now, now - x[0]));
}
