//! Tests: the window's MCP endpoint on a named pipe of the test's own, with
//! the test as its clients: one with the token is heard and answered, one
//! without is refused, and a client gone is told.

const std = @import("std");
const rstd = @import("rstd");
const agent_pipe = @import("../agent_pipe.zig");
const ide = @import("../../ide/__root__.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Event = ide.agents.Endpoint.Event;
const pipe = rstd.windows.pipe;

const token = "0123456789abcdef0123456789abcdef";

/// The events taken within about two seconds, until `want` of them came.
fn waitFor(e: ide.agents.Endpoint, arena: Allocator, out: *std.ArrayList(Event), want: usize) !void {
    for (0..200) |_| {
        try e.take(arena, out);
        if (out.items.len >= want) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
}

fn readLine(c: pipe.Connection, buf: []u8) ![]const u8 {
    var n: usize = 0;
    while (std.mem.findScalar(u8, buf[0..n], '\n') == null) n += try c.read(buf[n..]);
    return buf[0..n];
}

test "gui agent pipe: a client with the token heard and answered, one without refused, one gone told" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const base: agent_pipe.Base = .{ .io = testing.io };
    const st = agent_pipe.starter(&base);
    var name_buf: [64]u8 = undefined;
    var salt: [8]u8 = undefined;
    testing.io.random(&salt);
    const name = try std.fmt.bufPrint(&name_buf, "riptide-test-{s}", .{&std.fmt.bytesToHex(salt, .lower)});
    const e = try st.start(st.ctx, testing.allocator, name, token, null);
    defer e.close();

    // a wrong token: the pipe is closed on the client
    const stranger = try pipe.connect(testing.allocator, name);
    defer stranger.close();
    try stranger.writeAll("00000000000000000000000000000000\n{\"jsonrpc\":\"2.0\",\"method\":\"x\"}\n");
    var buf: [256]u8 = undefined;
    try testing.expectError(error.Closed, stranger.read(&buf));

    const client = try pipe.connect(testing.allocator, name);
    try client.writeAll(token ++ "\n{\"a\":1}\r\n");
    try client.writeAll("{\"b\":2}\n");
    var events: std.ArrayList(Event) = .empty;
    try waitFor(e, arena, &events, 2);
    try testing.expectEqual(@as(usize, 2), events.items.len);
    // the stranger's message never came
    try testing.expectEqualStrings("{\"a\":1}", events.items[0].message.body);
    try testing.expectEqualStrings("{\"b\":2}", events.items[1].message.body);
    const conn = events.items[0].message.conn;

    try e.send(conn, "{\"ok\":true}");
    try testing.expectEqualStrings("{\"ok\":true}\n", try readLine(client, &buf));

    client.close();
    events.clearRetainingCapacity();
    try waitFor(e, arena, &events, 1);
    try testing.expectEqual(@as(usize, 1), events.items.len);
    try testing.expectEqual(conn, events.items[0].closed);
    // nothing to answer once it went
    try e.send(conn, "{}");
}
