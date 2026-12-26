//! Tests: what runs goes on in a new frame that has the old one's state by
//! way of the text (#787): a shell, the agents' MCP server and a call that
//! waits; and where the text and what is handed over do not fit, the new
//! frame is not made and all of it goes on in the old.

const std = @import("std");
const expectFields = @import("fields.zig").expect;
const over_mod = @import("over.zig");
const running = @import("../running.zig");
const settled = @import("../settled.zig");
const terminal_view = @import("../../terminal_view.zig");
const terminals = @import("../../terminal/Terminals.zig");
const view_tabs = @import("../../view_tabs.zig");
const whole = @import("../whole.zig");
const FakeEndpoint = @import("../../agents/_test/fake_endpoint.zig");
const FakePty = @import("../../_test/fake_pty.zig").Fake;
const Fixture = @import("../../_test/frame.zig").Fixture;
const Frame = @import("../../Frame.zig");

const testing = std.testing;
const gpa = testing.allocator;
const over = over_mod.over;

/// Row `r` of the first terminal's screen, trailing blanks cut, in `buf`.
fn rowText(buf: []u8, f: *Fixture, r: u16) ![]const u8 {
    var n: usize = 0;
    for (f.frame.terminals.list.items[0].screen.row(r)) |c| n += try std.unicode.utf8Encode(c.char, buf[n..]);
    return std.mem.trimEnd(u8, buf[0..n], " ");
}

fn openTerminal(f: *Fixture, fake: *FakePty) !void {
    try f.init();
    errdefer f.deinit();
    f.frame.terminals.starter = .{ .ctx = fake, .start = FakePty.start };
    f.frame.terminals.profiles.setHost("system");
    _ = try view_tabs.show(&f.frame, terminal_view.name);
    for (0..2) |_| try f.step();
    try fake.output.appendSlice(gpa, "hi there\r\n> ");
    try f.step();
}

test "ide saved running: a shell goes on in a new frame, with its screen, and ends with it" {
    var fake: FakePty = .{};
    defer fake.deinit();
    var f: [2]Fixture = undefined;
    try openTerminal(&f[0], &fake);
    over(&f[0], &f[1], null) catch |err| {
        f[0].deinit();
        return err;
    };
    {
        defer f[1].deinit();
        try testing.expectEqual(@as(usize, 0), fake.closed);
        for (0..2) |_| try f[1].step();
        try testing.expectEqual(@as(usize, 1), fake.starts);
        var buf: [4096]u8 = undefined;
        try testing.expectEqualStrings("hi there", try rowText(&buf, &f[1], 0));
        try fake.output.appendSlice(gpa, "more");
        try f[1].step();
        try testing.expectEqualStrings("> more", try rowText(&buf, &f[1], 1));
        const s = f[1].frame.terminals.list.items[0];
        try (s.pty orelse return error.TestUnexpectedResult).write("x");
        try testing.expectEqualStrings("x", fake.written.items);
    }
    try testing.expectEqual(@as(usize, 1), fake.closed);
}

test "ide saved running: what does not fit leaves all of it with the old frame" {
    var fake: FakePty = .{};
    defer fake.deinit();
    var f: [2]Fixture = undefined;
    try openTerminal(&f[0], &fake);
    defer f[0].deinit();
    const d = try f[0].frame.documents.adopt("new.zig", try gpa.dupe(u8, "const a = 1;\n"));
    try d.buf.replace(.{ .min = 0, .max = 0 }, "// not saved\n");
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const good = try whole.write(arena, &f[0].frame);

    // each part cut off, and gone
    for (good.parts[1..], 1..) |_, i| for ([_]bool{ true, false }) |cut| {
        var bad = good;
        const parts = try arena.dupe(whole.Part, good.parts);
        if (cut) parts[i].text = ".{ .x" else parts[i].name = "other";
        bad.parts = parts;
        try testing.expectError(error.BadSaved, over_mod.make(&bad, &f[0], &f[1], null));
    };
    // a shell more than the text has, and one less
    var bad = good;
    bad.handles.terminals = &.{ good.handles.terminals[0], good.handles.terminals[0] };
    try testing.expectError(error.BadSaved, over_mod.make(&bad, &f[0], &f[1], null));
    bad.handles.terminals = &.{};
    try testing.expectError(error.BadSaved, over_mod.make(&bad, &f[0], &f[1], null));
    // a text that is not the one written
    const parts = try arena.dupe(whole.Part, good.parts);
    for (parts) |*p| if (std.mem.eql(u8, p.name, "texts")) {
        p.text = try arena.dupeSentinel(u8, try std.mem.replaceOwned(u8, arena, p.text, "not saved", "not saveD"), 0);
    };
    bad = .{ .parts = parts, .handles = good.handles };
    try testing.expectError(error.BadSaved, over_mod.make(&bad, &f[0], &f[1], null));

    try testing.expectEqual(@as(usize, 0), fake.closed);
    try fake.output.appendSlice(gpa, "still");
    try f[0].step();
    var buf: [4096]u8 = undefined;
    try testing.expectEqualStrings("> still", try rowText(&buf, &f[0], 1));
    try testing.expect(d.buf.isModified());
}

test "ide saved running: an agent's client and its call that waits are answered by the new frame" {
    var fake: FakeEndpoint = .{ .gpa = gpa };
    defer fake.deinit();
    var f: [2]Fixture = undefined;
    try f[0].init();
    var there: usize = 0;
    defer f[there].deinit();
    f[0].frame.io = testing.io;
    f[0].frame.mcp.starter = .{ .ctx = &fake, .start = FakeEndpoint.start };
    try testing.expect(try f[0].frame.mcp.ensure(testing.io));
    try fake.message(1,
        \\{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}
    );
    try f[0].step();
    try f[0].frame.mcp.waiting.append(gpa, .{ .conn = 1, .serial = 7, .tries = 1, .body = try gpa.dupe(u8,
        \\{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"get_project","arguments":{}}}
    ) });
    const name = try gpa.dupe(u8, f[0].frame.mcp.name());
    defer gpa.free(name);
    try over(&f[0], &f[1], null);
    there = 1;
    try testing.expect(!fake.closed);
    try testing.expectEqualStrings(name, f[1].frame.mcp.name());
    try testing.expectEqualStrings(fake.token, &f[1].frame.mcp.token);
    const before = fake.sent.items.len;
    try f[1].step();
    try testing.expect(std.mem.find(u8, try fake.lastSent(), "\"id\":9") != null);
    try testing.expectEqual(before + 1, fake.sent.items.len);
    try fake.message(1, "{\"jsonrpc\":\"2.0\",\"id\":10,\"method\":\"ping\"}");
    try f[1].step();
    try testing.expect(std.mem.find(u8, try fake.lastSent(), "\"id\":10") != null);
}

test "ide saved running: a question, an open list and a command given are waited for" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const fr = &f.frame;
    try testing.expectEqual(null, settled.waitsUntil(fr));
    try fr.queue.push("inc_window_font_size", .{});
    try testing.expect(settled.waitsUntil(fr) != null);
    try f.step();
    try testing.expectEqual(null, settled.waitsUntil(fr));
    fr.lister.open = true;
    try testing.expect(settled.waitsUntil(fr) != null);
    fr.lister.open = false;
    fr.menu_open = true;
    try testing.expect(settled.waitsUntil(fr) != null);
    fr.menu_open = false;
    fr.exit_requested = true;
    try testing.expect(settled.waitsUntil(fr) != null);
}

test "ide saved running: what the agents, the servers' logs and the debugger left" {
    var f: [2]Fixture = undefined;
    try f[0].init();
    var there: usize = 0;
    defer f[there].deinit();
    const fr = &f[0].frame;
    fr.io = testing.io;
    const p = try fr.claude_ide.proposals.add("a change", 4, "a.zig", "one\ntwo\nthree\n", "one\n2\nthree\nfour\n");
    p.hunks[0] = .rejected;
    p.outcome = .{ .failed = try p.arena.allocator().dupe(u8, "it is gone") };
    fr.claude_ide.latest = try gpa.dupe(u8, "{}");
    const t = try fr.acp.entry(9);
    t.failed = try gpa.dupe(u8, "FileNotFound");
    try t.attachments.items.append(gpa, .{ .path = try gpa.dupe(u8, "a.zig"), .lines = .{ 1, 3 }, .png = try gpa.dupe(u8, ""), .number = 2, .note = try gpa.dupe(u8, "here") });
    fr.servers.logs.getPtr(.c).* = .{ .buf = try .initText(gpa, "I: started\n"), .of = 3, .shown = 11 };
    const d = &fr.debugger;
    try d.launch_error.appendSlice(gpa, "no such file");
    try d.run_to_file.appendSlice(gpa, "a.c");
    d.run_to_line = 12;
    try d.output.appendSlice(gpa, "\x1b[1m out\xff\n");
    d.last_run_kind = .single_step;
    const view = try d.tables.view(3);
    try view.setExpansion(.{}, .{ .child_id = 1 }, true);
    try view.setExpansion(.{ .child_id = 1 }, .{ .child_id = 2 }, true);
    try view.setExpansion(.{}, .{ .child_id = 1 }, false);

    try over(&f[0], &f[1], null);
    there = 1;
    const now = &f[1].frame;
    try testing.expectEqual(.rejected, now.claude_ide.proposals.list.items[0].hunks[0]);
    try testing.expectEqualStrings("FileNotFound", (now.acp.of(9) orelse return error.TestUnexpectedResult).failed);
    try testing.expectEqualStrings("\x1b[1m out\xff\n", now.debugger.output.items);
    try f[1].step();
}
