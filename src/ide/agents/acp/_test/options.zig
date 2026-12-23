//! Tests: an agent's options in its Agent tab (#537) with the fake agent:
//! the buttons in the agent's order; a boolean turned over by a click; the
//! choices listed, with their groups, and one chosen; a value refused; the
//! mode the agent changes itself; and an agent that gives modes only.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Connection = @import("../Connection.zig");
const options = @import("../options.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

const Run = struct {
    f: *Fixture,
    a: Allocator,

    fn conn(self: Run) ?*Connection {
        const t = self.f.frame.acp.tabs.items;
        return if (t.len == 0) null else t[0].conn;
    }

    /// Steps until the option `id` shows `want`, for five seconds at most.
    fn until(self: Run, id: []const u8, want: []const u8) !*Connection {
        for (0..500) |_| {
            try self.f.step();
            if (self.conn()) |c| if (c.option(id)) |o| if (std.mem.eql(u8, o.valueName(), want) and !c.session.running) return c;
            try testing.io.sleep(.fromMilliseconds(10), .awake);
        }
        return error.TestTimedOut;
    }

    fn click(self: Run, index: usize) !void {
        const p = try self.f.center(try self.a.print("###agent_option_set_{d}_{d}", .{ self.f.frame.acp.tabs.items[0].tab, index }));
        try self.f.h.moveMouse(p.x, p.y);
        try self.f.step();
        try self.f.h.press(.left);
        try self.f.h.release(.left);
        for (0..2) |_| try self.f.step();
    }
};

fn open(f: *Fixture, a: Allocator, root: []const u8, args: []const u8) !Run {
    const gpa = testing.allocator;
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const exe = try std.Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    f.h.size = .{ .x = 900, .y = 700 };
    f.frame.io = testing.io;
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.print("{s}{s}", .{ exe, args }) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("new_agent_session", .{});
    return .{ .f = f, .a = a };
}

test "ide agents acp options: buttons, a boolean, a choice, a value refused, the agent's own change" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const run = try open(&f, a, root, "");
    var c = try run.until("mode", "Ask");
    try testing.expectEqual(3, c.session.options.len);

    // a boolean turns over by a click
    try run.click(2);
    c = try run.until("web", "on");

    // the model's choices listed with their groups, the one now marked
    try run.click(1);
    try testing.expect(f.frame.lister.open);
    const list = try options.items(&f.frame, options.choices_tag, a);
    try testing.expectEqual(3, list.len);
    try testing.expectEqualStrings("current; Now", list[0].detail);
    try testing.expectEqualStrings("Old", list[2].detail);
    try testing.expectEqualStrings("model\nlarge", list[1].string);
    try f.frame.queue.push(list[1].command, .{ .string = list[1].string });
    c = try run.until("model", "Large");

    // one refused says so, and the value stays; the next change clears it
    try f.frame.queue.push(list[2].command, .{ .string = list[2].string });
    for (0..500) |_| {
        try f.step();
        if (c.notice.len != 0) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    try testing.expect(std.mem.find(u8, c.notice, "not offered any more") != null);
    try testing.expectEqualStrings("Large", (c.option("model") orelse return error.NoOption).valueName());

    // the command's list of the options, and the agent changing its mode
    const all = try options.items(&f.frame, options.options_tag, a);
    try testing.expectEqualStrings("Mode", all[0].name);
    try testing.expectEqualStrings("on; Lets the agent search.", all[2].detail);
    try testing.expect(try c.prompt("mode"));
    try testing.expectEqualStrings("", c.notice);
    _ = try run.until("mode", "Code");
}

test "ide agents acp options: an agent that gives modes only" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const run = try open(&f, a, root, " --modes");
    var c = try run.until("mode", "Ask");
    try testing.expect(c.session.modes);
    try f.frame.queue.push("set_agent_option", .{ .string = "mode\ncode" });
    c = try run.until("mode", "Code");
    try testing.expect(try c.prompt("mode"));
    _ = try run.until("mode", "Ask");
}
