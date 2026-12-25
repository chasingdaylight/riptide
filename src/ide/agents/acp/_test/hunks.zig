//! Tests: an ACP agent's edit decided hunk by hunk (#525) with the fake
//! agent: nothing answered while a hunk is open; one rejected rejects the
//! call and writes nothing; the hunk kept goes with the next prompt, whose
//! smaller edit is asked about again and written; all accepted allow it;
//! the whole accepted keeps the hunks already rejected out.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Agents = @import("../Agents.zig");
const Connection = @import("../Connection.zig");
const hunks = @import("../hunks.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;
const Io = std.Io;

const lines = "1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n";
const added = "a line the fake agent added\n";

fn until(f: *Fixture, comptime cond: fn (*Connection) bool) !*Connection {
    for (0..500) |_| {
        try f.step();
        if (f.frame.acp.tabs.items.len != 0) if (f.frame.acp.tabs.items[0].conn) |c| if (cond(c)) return c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn ready(c: *Connection) bool {
    return c.state == .ready and !c.session.running;
}

fn asking(c: *Connection) bool {
    return c.session.asked.items.len != 0;
}

/// Clicks the first button with the key `name` in the Agent tab's rows.
fn click(f: *Fixture, a: Allocator, name: []const u8) !void {
    // the view scrolls to its new rows first
    for (0..60) |_| try f.step();
    const tab = f.frame.acp.tabs.items[0].tab;
    const p = for (0..80) |i| {
        if (f.center(try a.print("###{s}_{d}_{d}", .{ name, tab, i }))) |p| break p else |_| {}
    } else return error.NoButton;
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    try f.step();
}

fn send(f: *Fixture, a: Allocator, text: []const u8) !void {
    const p = try f.center(try a.print("###agent_prompt_{d}", .{f.frame.acp.tabs.items[0].tab}));
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    for (0..2) |_| try f.step();
    try f.typeText(text);
    try f.key(.@"return", 0);
}

test "ide agents acp hunks: decided one by one, the kept ones told, the smaller edit made" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = lines });
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    const file = try Io.Dir.path.join(a, &.{ root, "a.txt" });
    const cwd = try std.process.currentPathAlloc(io, a);
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1000, .y = 900 };
    f.frame.io = io;
    try f.frame.acp.profiles.own.append(testing.allocator, .{ .name = try testing.allocator.dupe(u8, "Fake"), .command = try testing.allocator.dupe(u8, exe) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("new_agent_session", .{});
    var c = try until(&f, ready);

    // the first hunk rejected, the second kept: rejected once both are decided
    try testing.expect(try c.prompt(try a.print("both {s}", .{file})));
    c = try until(&f, asking);
    try click(&f, a, "agent_hunk_reject");
    try testing.expect(asking(c));
    try testing.expectError(error.NoButton, click(&f, a, "agent_retry"));
    try click(&f, a, "agent_hunk_accept");
    c = try until(&f, ready);
    try testing.expectEqualStrings(lines, try Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1 << 20)));
    const t: *Agents.Tab = &f.frame.acp.tabs.items[0];
    try testing.expectEqual(1, t.attachments.items.items.len);
    const note = t.attachments.items.items[0].note;
    try testing.expect(std.mem.endsWith(u8, note, "\n" ++ "```diff\n@@ -8,3 +8,4 @@\n 8\n 9\n 10\n+" ++ added ++ "```\n"));
    try testing.expect(std.mem.find(u8, note, file) != null);

    // told with the next prompt, the agent asks to make the smaller edit
    try send(&f, a, "go on");
    try testing.expectEqual(0, t.attachments.items.items.len);
    c = try until(&f, asking);
    try click(&f, a, "agent_accept");
    c = try until(&f, ready);
    try testing.expectEqualStrings(lines ++ added, try Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1 << 20)));

    // all accepted: allowed, both written
    try testing.expect(try c.prompt(try a.print("both {s}", .{file})));
    c = try until(&f, asking);
    try click(&f, a, "agent_hunk_accept");
    try click(&f, a, "agent_hunk_accept");
    c = try until(&f, ready);
    try testing.expectEqualStrings(added ++ lines ++ added ++ added, try Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1 << 20)));
    try testing.expectEqual(0, t.attachments.items.items.len);

    // the whole accepted with a hunk rejected keeps that one out; rejected whole, nothing is kept
    try testing.expect(try c.prompt(try a.print("both {s}", .{file})));
    c = try until(&f, asking);
    try testing.expect(!try hunks.decide(t, c, "edit", .{ .content = 0, .index = 0 }, .rejected, a));
    try testing.expect(asking(c));
    try testing.expect(try hunks.decide(t, c, "edit", null, .accepted, a));
    c = try until(&f, ready);
    try testing.expectEqual(1, t.attachments.items.items.len);
    t.attachments.dropNotes();
    try testing.expect(try c.prompt(try a.print("both {s}", .{file})));
    c = try until(&f, asking);
    try testing.expect(!try hunks.decide(t, c, "edit", .{ .content = 0, .index = 1 }, .accepted, a));
    try testing.expect(!try hunks.decide(t, c, "edit", null, .rejected, a));
    c = try until(&f, ready);
    try testing.expectEqual(0, t.attachments.items.items.len);
}
