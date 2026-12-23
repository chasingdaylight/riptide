//! Tests: what an agent says beside its messages (#538) in the Agent tab,
//! with the fake agent: its slash commands listed as they are typed,
//! completed by Tab and sent as a prompt; the session's
//! title in the tab's; its usage in the heading; a notice; and a plan in
//! Markdown, which goes when the agent removes it.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Connection = @import("../Connection.zig");
const heading = @import("../heading.zig");
const view = @import("../view.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn until(f: *Fixture, comptime cond: fn (*Connection) bool) !*Connection {
    for (0..500) |_| {
        try f.step();
        const t = f.frame.acp.tabs.items;
        if (t.len != 0) if (t[0].conn) |c| if (cond(c)) return c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn ready(c: *Connection) bool {
    return c.state == .ready and !c.session.running and c.session.commands.len != 0;
}

fn click(f: *Fixture, key: []const u8) !void {
    const p = try f.center(key);
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    for (0..3) |_| try f.step();
}

fn lastPrompt(c: *Connection) []const u8 {
    var i = c.session.messages.items.len;
    while (i > 0) {
        i -= 1;
        const m = &c.session.messages.items[i];
        if (m.role == .user) return m.text.items;
    }
    return "";
}

test "ide agents acp updates: slash commands, title, usage, notice, a plan in Markdown" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const exe = try std.Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 900, .y = 700 };
    f.frame.io = testing.io;
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.dupe(u8, exe) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("new_agent_session", .{});
    var c = try until(&f, ready);

    // typed in part and completed by Tab, then sent
    const tab = f.frame.tree.tabFromId(f.frame.acp.tabs.items[0].tab) orelse return error.NoTab;
    try click(&f, try a.print("###agent_prompt_{d}", .{tab.id}));
    try f.typeText("/st");
    for (0..2) |_| try f.step();
    try f.key(.tab, 0);
    for (0..2) |_| try f.step();
    try f.key(.@"return", 0);
    try testing.expectEqualStrings("/status", lastPrompt(c));
    c = try until(&f, ready);
    try testing.expectEqualStrings("Fake: Status asked", try view.title(a, tab, &f.frame));
    try testing.expectEqualStrings(", 53k of 200k tokens, 0.25 USD", try heading.usage(a, c.session.usage));
    try testing.expectEqual(1, c.session.notices.items.len);
    try testing.expectEqual(1, c.session.plans.items.len);
    for (0..2) |_| try f.step();

    // completed, and typed on after it; the plan removed, the title cleared
    try f.typeText("/fo");
    for (0..2) |_| try f.step();
    try f.key(.tab, 0);
    for (0..2) |_| try f.step();
    try f.typeText("notes");
    try f.key(.@"return", 0);
    try testing.expectEqualStrings("/forget notes", lastPrompt(c));
    c = try until(&f, ready);
    try testing.expectEqual(0, c.session.plans.items.len);
    try testing.expectEqualStrings("Fake", try view.title(a, tab, &f.frame));
}
