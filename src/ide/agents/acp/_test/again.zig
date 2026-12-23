//! Tests: an Agent tab's last session continued (#536), with the fake
//! agent: kept in the tab's settings; offered in its folder only; loaded
//! with its conversation; resumed without it; one the agent no longer has,
//! and an agent that continues none, giving a new session that says so.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Agents = @import("../Agents.zig");
const Connection = @import("../Connection.zig");
const again = @import("../again.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

fn ready(f: *Fixture) !*Connection {
    for (0..500) |_| {
        try f.step();
        const t = f.frame.acp.tabs.items;
        if (t.len != 0) if (t[0].conn) |c| if (c.state == .ready and !c.session.running) return c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

/// A frame with an Agent tab as the layout file restores it, its session
/// `id`, continued by its button with the agent run with `args`.
fn restored(f: *Fixture, a: Allocator, root: []const u8, args: []const u8, id: []const u8) !*Connection {
    const gpa = testing.allocator;
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const exe = try std.Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    f.h.size = .{ .x = 900, .y = 700 };
    f.frame.io = testing.io;
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.print("{s}{s}", .{ exe, args }) });
    const t = try f.frame.tree.openTab(f.frame.tree.focused, Agents.view_name);
    try f.frame.tree.setTabExpr(t, "Fake");
    try f.frame.tree.setTabSetting(t, again.session_setting, id);
    try f.frame.tree.setTabSetting(t, again.title_setting, "Old work");
    try f.frame.tree.setTabSetting(t, again.folder_setting, root);
    try f.step();
    // without the project of its folder there is nothing to continue
    try testing.expect(again.last(&f.frame, t) == null);
    try f.frame.queue.push("open_project", .{ .string = root });
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings("Old work", (again.last(&f.frame, t) orelse return error.NoLast).title);
    const p = try f.center(try a.print("###agent_again_{d}_0", .{t.id}));
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    return ready(f);
}

const Case = struct { args: []const u8 = "", id: []const u8 = "fake-session", messages: usize, notice: []const u8 = "" };

test "ide agents acp again: the last session continued" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    const cases = [_]Case{
        .{ .messages = 2 },
        .{ .args = " --resume", .messages = 0 },
        .{ .id = "gone", .messages = 0, .notice = "Unknown session" },
        .{ .args = " --forgetful", .messages = 0, .notice = "cannot continue" },
    };
    for (cases) |x| {
        var f: Fixture = undefined;
        try f.init();
        defer f.deinit();
        const c = try restored(&f, a, root, x.args, x.id);
        try testing.expectEqualStrings("fake-session", c.session.id);
        try testing.expectEqual(x.messages, c.session.messages.items.len);
        try testing.expectEqual(3, c.session.options.len);
        if (x.notice.len == 0) try testing.expectEqualStrings("", c.notice) else try testing.expect(std.mem.find(u8, c.notice, x.notice) != null);
        try testing.expect(try c.prompt("servers"));
        _ = try ready(&f);
        // the session now is the one kept, where the agent can take it up
        const t = f.frame.tree.tabFromId(f.frame.acp.tabs.items[0].tab) orelse return error.NoTab;
        const kept = t.setting(again.session_setting) orelse "";
        try testing.expectEqualStrings(if (std.mem.eql(u8, x.args, " --forgetful")) "" else "fake-session", kept);
    }
}
