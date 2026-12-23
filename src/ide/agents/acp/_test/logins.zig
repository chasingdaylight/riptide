//! Tests: an ACP agent's terminal login (#540), with the fake agent and a
//! pty of the tests' own: asked about with its command, folder and
//! variables; refused; failed; its tab closed; and made, after which the
//! agent starts again and has a session. And which programs it is offered to.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Fake = @import("../../../_test/fake_pty.zig").Fake;
const Connection = @import("../Connection.zig");
const logins = @import("../logins.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Io = std.Io;

fn conn(f: *Fixture) ?*Connection {
    if (f.frame.acp.tabs.items.len == 0) return null;
    return f.frame.acp.tabs.items[0].conn;
}

fn until(f: *Fixture, comptime cond: fn (*Fixture) bool) !void {
    for (0..500) |_| {
        try f.step();
        if (cond(f)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn wantsLogin(f: *Fixture) bool {
    return if (conn(f)) |c| c.state == .logging_in and c.term_login == null else false;
}

fn asked(f: *Fixture) bool {
    return f.frame.acp.asked() != null;
}

fn running(f: *Fixture) bool {
    const c = conn(f) orelse return false;
    return if (c.term_login) |l| l.tab != 0 else false;
}

fn ready(f: *Fixture) bool {
    return if (conn(f)) |c| c.state == .ready else false;
}

/// Presses the method's Log In and answers the question with `key`.
fn logIn(f: *Fixture, a: std.mem.Allocator, tab: u64, key: anytype) !void {
    try f.step();
    const p = try f.center(try a.print("###agent_login_{d}_0", .{tab}));
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    try until(f, asked);
    try f.step();
    try f.popupKey(key);
}

test "ide agents acp: a login in a terminal, then the agent started again" {
    const io = testing.io;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    const cwd = try std.process.currentPathAlloc(io, a);
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    var pty: Fake = .{};
    defer pty.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 900, .y = 700 };
    f.frame.io = io;
    f.frame.terminals.starter = .{ .ctx = &pty, .start = Fake.start };
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.print("\"{s}\" --login-terminal", .{exe}) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("new_agent_session", .{});
    try until(&f, wantsLogin);
    const tab = f.frame.acp.tabs.items[0].tab;

    // refused: nothing started
    try logIn(&f, a, tab, .esc);
    try until(&f, wantsLogin);
    try testing.expectEqual(0, pty.starts);

    // failed, said by its exit code; what was started is the agent's program
    try logIn(&f, a, tab, .@"return");
    try until(&f, running);
    try testing.expectEqualStrings(try logins.commandLine(a, &.{ exe, "--login-terminal" }, &.{"--do-login"}), pty.command);
    try testing.expectEqualStrings(root, pty.cwd);
    try testing.expectEqualStrings("FAKE_LOGIN", pty.env[0].name);
    // the keyboard is in the login's tab
    try testing.expect((f.frame.tree.focused.selected_tab orelse return error.NoTab).id != tab);
    pty.exit = 1;
    try until(&f, wantsLogin);
    try testing.expect(std.mem.find(u8, (conn(&f) orelse return error.NoAgent).notice, "code 1") != null);

    // its tab closed before it ended
    const agent = f.frame.tree.tabFromId(tab) orelse return error.NoTab;
    f.frame.tree.focusTab(agent.panel, agent);
    pty.exit = null;
    try logIn(&f, a, tab, .@"return");
    try until(&f, running);
    const l = (conn(&f) orelse return error.NoAgent).term_login orelse return error.NoLogin;
    f.frame.tree.closeTab(f.frame.tree.tabFromId(l.tab) orelse return error.NoTab);
    try until(&f, wantsLogin);

    // made: the agent, started again, finds itself logged in
    try logIn(&f, a, tab, .@"return");
    try until(&f, running);
    try tmp.dir.writeFile(io, .{ .sub_path = "fake-login.txt", .data = "" });
    pty.exit = 0;
    try until(&f, ready);
    try testing.expectEqual(3, pty.starts);
    try testing.expectEqual(tab, (f.frame.tree.focused.selected_tab orelse return error.NoTab).id);
}

test "ide agents acp: which agents a login in a terminal is offered to" {
    try testing.expect(logins.offered("C:\\a\\opencode.exe"));
    try testing.expect(logins.offered("opencode"));
    try testing.expect(!logins.offered("C:\\a\\claude-agent-acp.CMD"));
    try testing.expect(!logins.offered("a.bat"));
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings("a.exe acp \"x y\"", try logins.commandLine(arena_state.allocator(), &.{ "a.exe", "acp" }, &.{"x y"}));
}
