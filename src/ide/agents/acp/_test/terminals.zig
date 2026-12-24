//! Tests: an ACP agent's commands in RIPTIDE's terminals (#534), with the
//! fake agent and a pty of the tests' own: each asked in the popup, run in
//! a tab of its own beside the Output view as a program with its quoted
//! arguments and the agent's variables, waited for, its output read and
//! released, the tab kept and never started again; one killed; one
//! refused; one ended with its Agent tab. And the command line, the
//! question's detail and the output kept.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Fake = @import("../../../_test/fake_pty.zig").Fake;
const Connection = @import("../Connection.zig");
const terminals = @import("../terminals.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Io = std.Io;

fn until(f: *Fixture, comptime cond: fn (*Fixture) bool) !void {
    for (0..500) |_| {
        try f.step();
        if (cond(f)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn conn(f: *Fixture) ?*Connection {
    if (f.frame.acp.tabs.items.len == 0) return null;
    return f.frame.acp.tabs.items[0].conn;
}

fn ready(f: *Fixture) bool {
    const c = conn(f) orelse return false;
    return c.state == .ready and !c.session.running;
}

fn asked(f: *Fixture) bool {
    return f.frame.acp.asked() != null;
}

fn lastText(f: *Fixture) []const u8 {
    const c = conn(f) orelse return "";
    const m = c.session.messages.items;
    return if (m.len == 0) "" else m[m.len - 1].text.items;
}

fn lastUser(c: *Connection) []const u8 {
    var last: []const u8 = "";
    for (c.session.messages.items) |m| if (m.role == .user) {
        last = m.text.items;
    };
    return last;
}

/// Sends `text` and answers the question it brings with `key`.
fn run(f: *Fixture, text: []const u8, key: anytype) !void {
    const c = conn(f) orelse return error.NoAgent;
    try testing.expect(try c.prompt(text));
    try until(f, asked);
    try f.step();
    try f.popupKey(key);
}

test "ide agents acp: an agent's commands asked about, run in tabs of their own, read, killed and released" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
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
    f.frame.terminals.profiles.setHost("packaged");
    const gpa = testing.allocator;
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.dupe(u8, exe) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("new_agent_session", .{});
    try until(&f, ready);
    const agent_tab = f.frame.acp.tabs.items[0].tab;

    // asked, with the command line, the folder and the variables
    const first = conn(&f) orelse return error.NoAgent;
    try testing.expect(try first.prompt("run cmd.exe /c echo hi"));
    try until(&f, asked);
    try f.step();
    const q = f.frame.acp.question.asked orelse return error.NotAsked;
    try testing.expectEqualStrings("Let the agent run this command?", q.title);
    try testing.expectEqualStrings(try a.print("cmd.exe /c echo hi\nby Command Prompt\nin {s}\nwith FAKE_AGENT=1", .{root}), q.detail);
    try f.popupKey(.@"return");
    for (0..500) |_| {
        try f.step();
        if (pty.starts == 1) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqualStrings("\"cmd.exe\" /s /c \"cmd.exe /c echo hi\"", pty.command);
    try testing.expectEqualStrings(root, pty.cwd);
    try testing.expectEqualStrings("FAKE_AGENT", pty.env[0].name);
    const c = conn(&f) orelse return error.NoAgent;
    try testing.expectEqual(1, c.terminals.items.len);
    const term_tab = f.frame.tree.tabFromId(c.terminals.items[0].tab) orelse return error.NoTab;
    try testing.expectEqualStrings(terminals.view_name, term_tab.view);
    // the keyboard stays on the Agent tab
    try testing.expectEqual(agent_tab, (f.frame.tree.focused.selected_tab orelse return error.NoTab).id);
    try testing.expect(c.session.running);

    // ended: waited for, read and released; the tab stays and is not started again
    try pty.output.appendSlice(gpa, "hi\r\n");
    pty.exit = 0;
    try until(&f, ready);
    try testing.expectEqualStrings("exit 0: hi", lastText(&f));
    try testing.expect(c.terminals.items[0].released);
    // the popup gave the keys back to the prompt
    try f.step();
    try f.typeText("servers");
    try f.key(.@"return", 0);
    try testing.expectEqualStrings("servers", lastUser(c));
    try until(&f, ready);
    const s = f.frame.terminals.of(term_tab.id) orelse return error.NoSession;
    try f.frame.terminals.restart(s);
    try testing.expectEqual(1, pty.starts);

    // killed before it ends
    try run(&f, "kill cmd.exe /c pause", .@"return");
    try until(&f, ready);
    try testing.expectEqualStrings("exit 1: ", lastText(&f));
    try testing.expectEqual(1, pty.kills);

    // refused
    try run(&f, "run del.exe x", .esc);
    try until(&f, ready);
    try testing.expectEqualStrings("The command was refused.", lastText(&f));
    try testing.expectEqual(2, pty.starts);

    // allowed for the session by the third button, the next runs unasked
    const again = conn(&f) orelse return error.NoAgent;
    try testing.expect(try again.prompt("kill cmd.exe /c pause"));
    try until(&f, asked);
    try f.step();
    const more = try f.center("###popup_more");
    try f.h.moveMouse(more.x, more.y);
    // the popup takes no answer in its first moments
    for (0..60) |_| try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    try until(&f, ready);
    try testing.expect(again.commands_allowed);
    try testing.expectEqual(3, pty.starts);
    try testing.expect(try again.prompt("kill cmd.exe /c pause"));
    try until(&f, ready);
    try testing.expectEqual(4, pty.starts);
    try testing.expect(f.frame.acp.asked() == null);

    // a trusted project allows them in any session
    again.commands_allowed = false;
    try testing.expect(!terminals.allowed(&f.frame, again));
    const p = if (f.frame.projects.current) |*p| p else return error.NoProject;
    const file = try p.settingsPath(testing.allocator);
    defer testing.allocator.free(file);
    try f.frame.trust.add(file);
    try testing.expect(terminals.allowed(&f.frame, again));
    f.frame.acp.profiles.allow_commands = false;
    try testing.expect(!terminals.allowed(&f.frame, again));
    f.frame.acp.profiles.allow_commands = true;

    // one running when its Agent tab is closed ends with it
    try testing.expect(try again.prompt("run cmd.exe /c pause"));
    for (0..500) |_| {
        try f.step();
        if (pty.starts == 5) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    f.frame.tree.closeTab(f.frame.tree.tabFromId(agent_tab) orelse return error.NoTab);
    try f.step();
    try testing.expectEqual(4, pty.kills);
}

test "ide agents acp: a command's question and its output" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("npm\nby Bash\nin C:\\p\\sub", try terminals.detail(a, "npm", "Bash", "C:\\p\\sub", "C:\\p", &.{}));
    try testing.expectEqualStrings("npm\nby Bash\nin C:\\P\\", try terminals.detail(a, "npm", "Bash", "C:\\P\\", "C:\\p", &.{}));
    try testing.expectEqualStrings("npm\nby Bash\nin D:\\q, outside the project's folder\nwith A=1, B=2", try terminals.detail(a, "npm", "Bash", "D:\\q", "C:\\p", &.{ .{ .name = "A", .value = "1" }, .{ .name = "B", .value = "2" } }));
    try testing.expectEqualStrings("a b\\u{a}c\\u{202e}", try terminals.plain(a, "a b\nc\u{202e}"));
    const gone = try terminals.output(a, null, null);
    try testing.expectEqualStrings("", gone.text);
    try testing.expect(terminals.exitOf(null) != null);
}
