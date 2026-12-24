//! Tests: the debugger's tools that change something, from a made-up stop
//! with no engine: each asks in RIPTIDE's popup until it is answered, Yes
//! doing it through the window's commands and the project, No refusing
//! it; none asked in a project the user trusts; a question
//! withdrawn when its client goes; the setting kept in the user's file.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const project = @import("../../../project/__root__.zig");
const FakeEndpoint = @import("fake_endpoint.zig");
const calls = @import("call.zig");
const control_tools = @import("../control_tools.zig");
const trust = @import("../../trust.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

/// A project in `tmp` with a target, opened in `f`.
fn openProject(f: *Fixture, tmp: *std.testing.TmpDir, a: Allocator, text: []const u8) !void {
    try tmp.dir.writeFile(testing.io, .{ .sub_path = project.Settings.file_name, .data = text });
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
}

test "ide agent control tools: asked in the popup, Yes doing it, No refusing it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var fake: FakeEndpoint = .{ .gpa = testing.allocator };
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, a, "");
    f.frame.mcp.starter = .{ .ctx = &fake, .start = FakeEndpoint.start };
    try testing.expect(try f.frame.mcp.ensure(f.frame.io));

    // a watch asked for: the popup says it, and nothing is answered yet
    try fake.callTool(1, 1, "add_watch", "{\"expression\":\"x + 1\"}");
    try f.step();
    try f.step();
    try testing.expect(has(&f, "Let the agent add a watch?") and has(&f, "x + 1"));
    try testing.expectEqual(@as(usize, 0), fake.sent.items.len);
    // a second call waits behind it, unasked
    try fake.callTool(1, 2, "add_watch", "{\"expression\":\"y\"}");
    for (0..3) |_| try f.step();
    try testing.expectEqual(@as(usize, 0), fake.sent.items.len);

    // Yes: the watch is the project's, the answer its number
    try f.popupKey(.@"return");
    try testing.expectEqual(@as(usize, 1), fake.sent.items.len);
    try testing.expect(std.mem.find(u8, fake.sent.items[0].body, "number\\\":1") != null);
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try testing.expectEqualStrings("x + 1", p.settings.debugging.watches.items[0]);

    // the second asked next; No refuses it
    try f.step();
    try testing.expect(has(&f, "Let the agent add a watch?") and has(&f, "y"));
    try f.popupKey(.esc);
    try testing.expectEqual(@as(usize, 2), fake.sent.items.len);
    try testing.expect(std.mem.find(u8, fake.sent.items[1].body, "said No") != null);
    try testing.expect(std.mem.find(u8, fake.sent.items[1].body, "\"isError\":true") != null);
    try testing.expectEqual(@as(usize, 1), p.settings.debugging.watches.items.len);

    // a question whose client goes is withdrawn
    try fake.callTool(1, 3, "remove_watch", "{\"number\":1}");
    try f.step();
    try f.step();
    try testing.expect(has(&f, "Let the agent remove a watch?"));
    try fake.events.append(testing.allocator, .{ .closed = 1 });
    try f.step();
    try f.step();
    try testing.expect(!has(&f, "Let the agent remove a watch?"));
    try testing.expect(f.frame.mcp.asked() == null);
    try testing.expectEqual(@as(usize, 1), p.settings.debugging.watches.items.len);
}

test "ide agent control tools: a trusted project, none asked: breakpoints, watches and the Debug menu's commands" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, a, "target: { executable: \"a.exe\" }\n");
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try f.frame.trust.add(try p.settingsPath(a));
    f.frame.mcp.allow_control = true;
    try testing.expect(trust.controlAllowed(&f.frame));
    const d = &p.settings.debugging;

    // a line's breakpoint, from the project's folder, with a condition; again, the same one
    const set = try calls.call(&f, a, "set_breakpoint", "{\"file\":\"main.c\",\"line\":4,\"condition\":\"n > 2\"}");
    try testing.expectEqual(@as(i64, 1), (try calls.get(set, "number")).integer);
    try testing.expectEqual(@as(u32, 4), d.breakpoints.items[0].line);
    try testing.expectEqualStrings("main.c", d.breakpoints.items[0].file);
    try testing.expectEqualStrings("n > 2", d.breakpoints.items[0].condition);
    _ = try calls.call(&f, a, "set_breakpoint", "{\"address\":\"main\"}");
    const again = try calls.call(&f, a, "set_breakpoint", "{\"address\":\"main\"}");
    try testing.expect((try calls.get(again, "already")).bool);
    try testing.expectEqual(@as(usize, 2), d.breakpoints.items.len);
    _ = try calls.call(&f, a, "remove_breakpoint", "{\"number\":1}");
    try testing.expectEqual(@as(usize, 1), d.breakpoints.items.len);
    try testing.expectEqualStrings("main", d.breakpoints.items[0].address);
    try testing.expectError(error.ToolFailed, calls.call(&f, a, "remove_breakpoint", "{\"number\":5}"));
    try testing.expectError(error.ToolFailed, calls.call(&f, a, "set_breakpoint", "{\"line\":3}"));

    // watches
    _ = try calls.call(&f, a, "add_watch", "{\"expression\":\"n\"}");
    _ = try calls.call(&f, a, "add_watch", "{\"expression\":\"m\"}");
    _ = try calls.call(&f, a, "remove_watch", "{\"number\":1}");
    try testing.expectEqual(@as(usize, 1), d.watches.items.len);
    try testing.expectEqualStrings("m", d.watches.items[0]);

    // the Debug menu's commands, queued as their keys queue them
    _ = try calls.call(&f, a, "run", "{\"target\":1}");
    try testing.expectEqualStrings("select_target", (f.frame.queue.next() orelse return error.TestUnexpectedResult).name);
    try testing.expectEqualStrings("run", (f.frame.queue.next() orelse return error.TestUnexpectedResult).name);
    try testing.expectError(error.ToolFailed, calls.call(&f, a, "step", "{\"kind\":\"over\"}"));
    try testing.expectError(error.ToolFailed, calls.call(&f, a, "halt", "{}"));
    try testing.expectError(error.ToolFailed, calls.call(&f, a, "kill", "{}"));
    f.frame.debugger.stopped = .{ .thread = .{ .index = 1, .gen = 1 }, .process = .{ .index = 2, .gen = 1 }, .vaddr = 0 };
    f.frame.debugger.processes = 1;
    defer {
        f.frame.debugger.stopped = null;
        f.frame.debugger.processes = 0;
    }
    _ = try calls.call(&f, a, "step", "{\"kind\":\"over\",\"unit\":\"instruction\"}");
    try testing.expectEqualStrings("step_over_inst", (f.frame.queue.next() orelse return error.TestUnexpectedResult).name);
    _ = try calls.call(&f, a, "step", "{\"kind\":\"out\"}");
    try testing.expectEqualStrings("step_out", (f.frame.queue.next() orelse return error.TestUnexpectedResult).name);
    _ = try calls.call(&f, a, "kill", "{}");
    try testing.expectEqualStrings("kill_all", (f.frame.queue.next() orelse return error.TestUnexpectedResult).name);
    try testing.expectError(error.ToolFailed, calls.call(&f, a, "step", "{\"kind\":\"sideways\"}"));
    // writing needs the engine
    try testing.expectError(error.ToolFailed, calls.call(&f, a, "write_value", "{\"expression\":\"n\",\"value\":\"3\"}"));
}

test "ide agent control tools: they are asked in a trusted project too until the user's setting is on, which is kept" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, arena.allocator(), "");
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    // off by default, and nothing is written for it
    try testing.expect(!f.frame.mcp.allow_control);
    const default = try f.frame.userText(arena.allocator());
    try testing.expect(std.mem.find(u8, default, "agents_control_debugger") == null);
    // on alone, it allows nothing
    try f.frame.mcp.readUser("agents_control_debugger: 1\n");
    try testing.expect(!trust.controlAllowed(&f.frame));
    try f.frame.trust.add(try p.settingsPath(arena.allocator()));
    try testing.expect(trust.controlAllowed(&f.frame));
    const text = try f.frame.userText(arena.allocator());
    try testing.expect(std.mem.find(u8, text, "agents_control_debugger: 1") != null);
    try f.frame.mcp.readUser("agents_control_debugger: false\n");
    try testing.expect(!trust.controlAllowed(&f.frame));
}

test "ide agent control tools: bytes in hexadecimal" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualSlices(u8, &.{ 0x48, 0x8b, 0x00 }, (try control_tools.parseHex(a, "48 8B 00")) orelse return error.TestUnexpectedResult);
    try testing.expect(try control_tools.parseHex(a, "4") == null);
    try testing.expect(try control_tools.parseHex(a, "zz") == null);
}
