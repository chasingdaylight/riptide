//! Tests: programs that run go on in a new frame that has the old one's
//! state by way of the text (#787): a language server, an agent asked in
//! the middle of its turn, and a program under the debugger.

const std = @import("std");
const build_options = @import("build_options");
const dbg_test = @import("../../debugger/_test/debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const over = @import("over.zig").over;
const problems = @import("../../problems.zig");
const Connection = @import("../../agents/__root__.zig").acp.Connection;
const FakeEndpoint = @import("../../agents/_test/fake_endpoint.zig");
const Fixture = @import("../../_test/frame.zig").Fixture;
const Frame = @import("../../Frame.zig");
const Session = @import("../../debugger/_test/Session.zig");
const Settings = @import("../../../project/Settings.zig");

const testing = std.testing;
const gpa = testing.allocator;
const io = testing.io;
const Io = std.Io;

/// Steps until the list has `n` problems, for five seconds at most.
fn waitProblems(f: *Fixture, n: usize) ![]const problems.Problem {
    for (0..500) |_| {
        try f.step();
        const all = try problems.list(&f.frame);
        if (all.len == n) return all;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn openRoot(f: *Fixture, a: std.mem.Allocator, tmp: *const testing.TmpDir) ![]const u8 {
    f.frame.io = io;
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    return root;
}

test "ide saved programs: a language server is told of the next change as of any other" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    var settings: Settings = .init(gpa);
    defer settings.deinit();
    settings.zig_server = try gpa.dupe(u8, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe }));
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = try settings.write(a) });
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 1;\nbad\n" });

    var f: [2]Fixture = undefined;
    try f[0].init();
    var there: usize = 0;
    defer f[there].deinit();
    const root = try openRoot(&f[0], a, &tmp);
    const path = try Io.Dir.path.join(a, &.{ root, "a.zig" });
    try f[0].frame.openFile(path);
    _ = try waitProblems(&f[0], 1);
    const process = (f[0].frame.servers.get(.zig) orelse return error.TestUnexpectedResult).process;

    try over(&f[0], &f[1], null);
    there = 1;
    // the same program, what it said last, and its answer to a change made here
    const server = f[1].frame.servers.get(.zig) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(process, server.process);
    try testing.expectEqualStrings("bad on line 2", (try waitProblems(&f[1], 1))[0].message);
    const d = f[1].frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try d.buf.replace(.{ .min = 0, .max = 0 }, "bad\n");
    d.buf.closeStep();
    try testing.expectEqualStrings("bad on line 1", (try waitProblems(&f[1], 2))[0].message);
    try testing.expectEqual(server, f[1].frame.servers.get(.zig) orelse return error.TestUnexpectedResult);
}

/// Steps until `cond` holds of the first agent, for five seconds at most.
fn until(f: *Fixture, comptime cond: fn (*Connection) bool) !*Connection {
    for (0..500) |_| {
        try f.step();
        if (f.frame.acp.tabs.items.len != 0) if (f.frame.acp.tabs.items[0].conn) |c| if (cond(c)) return c;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn ready(c: *Connection) bool {
    return c.state == .ready and !c.session.running;
}

fn asking(c: *Connection) bool {
    return c.session.asked.items.len != 0;
}

fn sameMcp(new: *Frame, old: *const Frame) void {
    new.mcp.starter = old.mcp.starter;
    new.mcp.exe = old.mcp.exe;
}

test "ide saved programs: an agent's question is answered in the new frame, and its turn goes on" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "on disk\n" });
    const cwd = try std.process.currentPathAlloc(io, a);
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    var fake: FakeEndpoint = .{ .gpa = gpa };
    defer fake.deinit();

    var f: [2]Fixture = undefined;
    try f[0].init();
    var there: usize = 0;
    defer f[there].deinit();
    f[0].h.size = .{ .x = 900, .y = 700 };
    f[0].frame.mcp.starter = .{ .ctx = &fake, .start = FakeEndpoint.start };
    f[0].frame.mcp.exe = "C:\\R\\riptide.exe";
    try f[0].frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.dupe(u8, exe) });
    const root = try openRoot(&f[0], a, &tmp);
    const file = try Io.Dir.path.join(a, &.{ root, "a.txt" });
    try f[0].frame.queue.push("new_agent_session", .{});
    var c = try until(&f[0], ready);
    // a plan and a session with something of each kind, then an edit to allow
    try testing.expect(try c.prompt("/status"));
    c = try until(&f[0], ready);
    try testing.expect(try c.prompt("hello"));
    c = try until(&f[0], ready);
    try testing.expect(try c.prompt(try a.print("edit {s}", .{file})));
    c = try until(&f[0], asking);
    const process = c.process;
    const entries = c.session.entries.items.len;

    try over(&f[0], &f[1], sameMcp);
    there = 1;
    c = try until(&f[1], asking);
    try testing.expectEqual(process, c.process);
    try testing.expectEqual(entries, c.session.entries.items.len);
    try testing.expectEqualStrings("Edit a.txt", c.session.tools.items[0].title);
    try c.choose("edit", "allow");
    c = try until(&f[1], ready);
    try testing.expectEqualStrings("on disk\na line the fake agent added\n", try Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1 << 20)));
    // another turn, by the numbers of the requests after those of before
    try testing.expect(try c.prompt("hello"));
    _ = try until(&f[1], ready);
}

test "ide saved programs: a program stopped in the debugger is stopped in the new frame, and is ended there" {
    var s: Session = undefined;
    try s.init(engine_harness.conditions_program, "loop_call");
    var there: ?*Fixture = &s.f;
    defer s.endRest();
    defer if (there) |f| f.deinit();
    const line = try stoppedLine(&s.f);
    var new: Fixture = undefined;
    try over(&s.f, &new, null);
    there = &new;
    try testing.expectEqual(line, try stoppedLine(&new));
    try testing.expect(new.frame.debugger.active());
    // its engine takes the next commands
    try new.frame.queue.push("step_over", .{});
    from_line = line;
    try dbg_test.stepUntil(&new, &s.woke, elsewhere);
    try new.frame.queue.push("kill_all", .{});
    try dbg_test.stepUntil(&new, &s.woke, ended);
}

fn stoppedLine(f: *const Fixture) !u32 {
    const stopped = f.frame.debugger.stopped orelse return error.TestUnexpectedResult;
    return (stopped.place orelse return error.TestUnexpectedResult).line;
}

var from_line: u32 = 0;

fn elsewhere(f: *Fixture) bool {
    return dbg_test.stoppedWithPlace(f) and (stoppedLine(f) catch 0) != from_line;
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active();
}
