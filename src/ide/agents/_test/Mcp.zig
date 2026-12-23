//! Tests: RIPTIDE's MCP server on an endpoint of the test's own: started
//! with the first agent's tab, its variables in the tab's environment, and
//! each connection answered at the next frame in its own era; and
//! opencode's entry in User Settings.

const std = @import("std");
const rstd = @import("rstd");
const frame_test = @import("../../_test/frame.zig");
const Endpoint = @import("../Endpoint.zig");
const Fake = @import("fake_endpoint.zig");
const Mcp = @import("../Mcp.zig");
const Frame = @import("../../Frame.zig");
const tools = @import("../tools.zig");
const launch = @import("../launch.zig");
const Profiles = @import("../../terminal/Profiles.zig");
const Wake = @import("../../../project/Process.zig").Wake;

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

const echo_tool = [_]rstd.mcp.Server.Tool{.{ .name = "echo", .description = "Gives its arguments back." }};

/// Gives its arguments back; with `"wait"` among them, only once it is
/// the last try.
fn echo(fr: *Frame, arena: Allocator, req: tools.Request) Allocator.Error!tools.Reply {
    _ = fr;
    const args = req.call.arguments orelse return .{ .answer = .{ .text = "no arguments", .is_error = true } };
    if (rstd.mcp.Server.field(args, "wait") != null and !req.last) return .later;
    return .{ .answer = .{ .text = try std.json.Stringify.valueAlloc(arena, args, .{}) } };
}

test "ide agents mcp: started with an agent's tab, its variables given, Claude's server on its command line" {
    var fake: Fake = .{ .gpa = testing.allocator };
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    f.frame.io = testing.io;
    f.frame.mcp.starter = .{ .ctx = &fake, .start = Fake.start };
    f.frame.mcp.pid = 42;
    f.frame.mcp.exe = "C:\\R\\riptide.exe";
    const found = [_]Profiles.Profile{
        .{ .name = "Fake Claude", .command = "claude", .agent = .claude },
        .{ .name = "Fake opencode", .command = "opencode", .agent = .opencode },
        .{ .name = "Shell", .command = "cmd.exe" },
    };
    f.frame.terminals.profiles.found = &found;

    // a shell's tab starts nothing
    const shell = try launch.start(&f.frame, arena, "Shell");
    try testing.expectEqualStrings("cmd.exe", shell.command);
    try testing.expectEqual(@as(usize, 0), fake.starts);

    const claude = try launch.start(&f.frame, arena, "Fake Claude");
    try testing.expectEqual(@as(usize, 1), fake.starts);
    try testing.expectEqual(@as(usize, 32), fake.token.len);
    try testing.expect(std.mem.startsWith(u8, fake.name, "riptide-mcp-42-"));
    try testing.expectEqualStrings("claude --mcp-config \"{\\\"mcpServers\\\":{\\\"riptide\\\":{\\\"type\\\":\\\"stdio\\\",\\\"command\\\":\\\"C:\\\\R\\\\riptide.exe\\\",\\\"args\\\":[\\\"mcp\\\"]}}}\"", claude.command);
    try testing.expectEqual(@as(usize, 3), claude.env.len);
    try testing.expectEqualStrings(Mcp.pipe_var, claude.env[0].name);
    try testing.expectEqualStrings(fake.name, claude.env[0].value);
    try testing.expectEqualStrings(fake.token, claude.env[1].value);
    try testing.expectEqualStrings("42", claude.env[2].value);

    // the same endpoint for the next agent; opencode's command as it is
    const opencode = try launch.start(&f.frame, arena, "Fake opencode");
    try testing.expectEqual(@as(usize, 1), fake.starts);
    try testing.expectEqualStrings("opencode", opencode.command);
    try testing.expectEqualStrings(fake.token, opencode.env[1].value);
}

test "ide agents mcp: each connection answered in its era, a tool called, a client gone" {
    var fake: Fake = .{ .gpa = testing.allocator };
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    f.frame.mcp.starter = .{ .ctx = &fake, .start = Fake.start };
    f.frame.mcp.tools = &echo_tool;
    f.frame.mcp.answer = echo;
    try testing.expect(try f.frame.mcp.ensure(f.frame.io));

    // a legacy client's handshake, a modern one's discovery
    try fake.message(1,
        \\{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}
    );
    try fake.message(2,
        \\{"jsonrpc":"2.0","id":"a","method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}
    );
    try f.step();
    try testing.expectEqual(@as(usize, 2), fake.sent.items.len);
    try testing.expectEqual(@as(u32, 1), fake.sent.items[0].conn);
    try testing.expect(std.mem.find(u8, fake.sent.items[0].body, "\"protocolVersion\":\"2025-03-26\"") != null);
    try testing.expectEqual(@as(u32, 2), fake.sent.items[1].conn);
    try testing.expect(std.mem.find(u8, fake.sent.items[1].body, "\"name\":\"echo\"") != null);
    try testing.expectEqual(@as(usize, 2), f.frame.mcp.sessions.items.len);

    // a call answered by the tool, at the frame
    try fake.message(1,
        \\{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"echo","arguments":{"x":1}}}
    );
    try f.step();
    try testing.expect(std.mem.find(u8, try fake.lastSent(), "\"text\":\"{\\\"x\\\":1}\"") != null);
    try testing.expect(std.mem.find(u8, try fake.lastSent(), "\"isError\":false") != null);

    // a call that waits is asked again each frame, and answered at the last
    // try; one canceled meanwhile is not answered
    const before = fake.sent.items.len;
    try fake.message(1,
        \\{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"echo","arguments":{"wait":1}}}
    );
    try fake.message(1,
        \\{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"echo","arguments":{"wait":2}}}
    );
    try f.step();
    try fake.message(1,
        \\{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":4}}
    );
    for (0..Mcp.max_tries - 2) |_| try f.step();
    try testing.expectEqual(before, fake.sent.items.len);
    try f.step();
    try testing.expectEqual(before + 1, fake.sent.items.len);
    try testing.expect(std.mem.find(u8, try fake.lastSent(), "\"id\":3") != null);
    try testing.expectEqual(@as(usize, 0), f.frame.mcp.waiting.items.len);

    // the client of 2 gone, its server and its calls with it
    try fake.message(2,
        \\{"jsonrpc":"2.0","id":"b","method":"tools/call","params":{"name":"echo","arguments":{"wait":3}}}
    );
    try f.step();
    try fake.events.append(testing.allocator, .{ .closed = 2 });
    try f.step();
    try testing.expectEqual(@as(usize, 1), f.frame.mcp.sessions.items.len);
    try testing.expectEqual(@as(usize, 0), f.frame.mcp.waiting.items.len);
}

test "ide agents mcp: no endpoint without the window's starter, and none tried again after failing" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    try testing.expect(!try f.frame.mcp.ensure(f.frame.io));
    const failing: Endpoint.Starter = .{ .start = struct {
        fn start(_: ?*anyopaque, _: Allocator, _: []const u8, _: []const u8, _: ?Wake) Endpoint.StartError!Endpoint {
            return error.CannotStart;
        }
    }.start };
    f.frame.mcp.starter = failing;
    try testing.expect(!try f.frame.mcp.ensure(f.frame.io));
    try testing.expect(f.frame.mcp.failed);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqual(@as(usize, 0), (try f.frame.mcp.env(arena_state.allocator())).len);
}

test "ide agents mcp: User Settings shows opencode's entry with an opencode profile, and copies it" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1400, .y = 1800 };
    f.frame.mcp.exe = "C:\\R\\riptide.exe";
    for (0..2) |_| try f.step();
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..2) |_| try f.step();
    try testing.expect(f.center("###opencode_mcp_copy") catch null == null);

    const found = [_]Profiles.Profile{.{ .name = "opencode", .command = "opencode", .agent = .opencode }};
    f.frame.terminals.profiles.found = &found;
    for (0..2) |_| try f.step();
    // the frame of the release copies it
    const at = try f.center("###opencode_mcp_copy");
    try f.h.moveMouse(at.x, at.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expectEqualStrings(
        \\{"mcp":{"riptide":{"type":"local","command":["C:\\R\\riptide.exe","mcp"]}}}
    , f.h.state.output.clipboard_text orelse "");
}
