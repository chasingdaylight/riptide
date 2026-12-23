//! Tests: the fake agent (`fake_agent.zig`) as a process on pipes: the
//! start, a turn of Markdown, a thought and a plan, an edit through the
//! client's file requests with its permission, a cancel while it asks, a
//! login first, and a version RIPTIDE does not speak.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const Connection = @import("../Connection.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Client = rstd.acp.Client;
const StopReason = rstd.acp.types.StopReason;

const Run = struct {
    c: *Connection,

    /// Polls until `cond` holds, for five seconds at most.
    fn until(self: Run, comptime cond: fn (*Connection) bool) !void {
        for (0..500) |_| {
            _ = try self.c.poll();
            if (cond(self.c)) return;
            try testing.io.sleep(.fromMilliseconds(10), .awake);
        }
        return error.TestTimedOut;
    }
};

fn ready(c: *Connection) bool {
    return c.state == .ready;
}

fn ended(c: *Connection) bool {
    return c.state == .ended;
}

fn loggingIn(c: *Connection) bool {
    return c.state == .logging_in;
}

fn turnOver(c: *Connection) bool {
    return !c.session.running;
}

fn fileAsked(c: *Connection) bool {
    return c.files.items.len != 0;
}

fn permissionAsked(c: *Connection) bool {
    return c.session.asked.items.len != 0;
}

fn start(a: Allocator, dir: []const u8, args: []const []const u8) !Run {
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const exe = try std.Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    const argv = try std.mem.concat(a, []const u8, &.{ &.{exe}, args });
    return .{ .c = try Connection.start(testing.allocator, testing.io, argv, dir, &.{}, .{}) };
}

fn tmpPath(a: Allocator, tmp: *const testing.TmpDir) ![]const u8 {
    return std.Io.Dir.cwd().realPathFileAlloc(testing.io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
}

test "ide agents acp connection: a turn, an edit through the files, a cancel" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const dir = try tmpPath(a, &tmp);
    const run = try start(a, dir, &.{});
    const c = run.c;
    defer c.finish();
    try run.until(ready);
    try testing.expectEqualStrings("fake-acp", c.agent.name);
    try testing.expectEqualStrings("fake-session", c.session.id);
    try testing.expect(std.mem.find(u8, c.log.items, "fake agent: started") != null);

    // Markdown, a thought and a plan
    try testing.expect(try c.prompt("hello"));
    try testing.expect(!try c.prompt("again"));
    try run.until(turnOver);
    try testing.expectEqual(@as(?StopReason, .end_turn), c.session.last_stop);
    try testing.expectEqual(3, c.session.messages.items.len);
    try testing.expectEqual(.thought, c.session.messages.items[1].role);
    try testing.expect(std.mem.startsWith(u8, c.session.messages.items[2].text.items, "# Hello"));
    try testing.expectEqual(3, c.session.plans.items[0].value.content.items.len);

    // an edit: the read answered, the permission given, the write answered
    const file = try std.Io.Dir.path.join(a, &.{ dir, "a.txt" });
    try testing.expect(try c.prompt(try a.print("edit {s}", .{file})));
    try run.until(fileAsked);
    try testing.expect(!c.files.items[0].write);
    try c.answerFile(0, try Client.answerRead(testing.allocator, c.files.items[0].id, "first\n"));
    try run.until(permissionAsked);
    const t = c.session.tool("edit") orelse return error.NoTool;
    try testing.expectEqual(.diff, std.meta.activeTag(t.content[0]));
    try c.choose("edit", "allow");
    try run.until(fileAsked);
    try testing.expect(c.files.items[0].write);
    try testing.expectEqualStrings("first\na line the fake agent added\n", c.files.items[0].content);
    try c.answerFile(0, try Client.answerWrite(testing.allocator, c.files.items[0].id));
    try run.until(turnOver);
    try testing.expectEqual(.completed, (c.session.tool("edit") orelse return error.NoTool).status);

    // a cancel while the agent asks: the request answered, the turn canceled
    try testing.expect(try c.prompt("wait"));
    try run.until(permissionAsked);
    try c.cancel();
    try testing.expectEqual(0, c.session.asked.items.len);
    try run.until(turnOver);
    try testing.expectEqual(@as(?StopReason, .cancelled), c.session.last_stop);
    try testing.expect((c.session.tool("run") orelse return error.NoTool).canceled);
}

test "ide agents acp connection: a login first, and a version not spoken" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const dir = try tmpPath(a, &tmp);
    {
        const run = try start(a, dir, &.{"--login"});
        defer run.c.finish();
        try run.until(loggingIn);
        try testing.expectEqual(1, run.c.agent.auth_methods.len);
        try run.c.login(run.c.agent.auth_methods[0].id);
        try run.until(ready);
    }
    {
        const run = try start(a, dir, &.{"--version-2"});
        defer run.c.finish();
        try run.until(ended);
        try testing.expect(std.mem.find(u8, run.c.notice, "version 2") != null);
    }
}
