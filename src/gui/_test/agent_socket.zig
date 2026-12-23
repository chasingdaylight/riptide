//! Tests: Claude Code's `ide` endpoint on the loopback, with the test as
//! its clients, which mask their frames as the CLI does: one with the
//! token is heard and answered, pings and a large message included; one
//! without it, or with an `Origin`, is refused; a client gone is told; and
//! the endpoint closes with a client still connected.

const std = @import("std");
const rstd = @import("rstd");
const agent_socket = @import("../agent_socket.zig");
const ide = @import("../../ide/__root__.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Event = ide.agents.Endpoint.Event;
const net = std.Io.net;
const ws = rstd.websocket;
const io = testing.io;

const token = "0123456789abcdef0123456789abcdef";

/// The events taken within about five seconds, until `want` of them came.
fn waitFor(e: ide.agents.Endpoint, arena: Allocator, out: *std.ArrayList(Event), want: usize) !void {
    for (0..500) |_| {
        try e.take(arena, out);
        if (out.items.len >= want) return;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
}

/// A client as Claude Code's CLI is one.
const Client = struct {
    stream: net.Stream,
    in_buf: [4096]u8 = undefined,
    out_buf: [4096]u8 = undefined,
    reader: net.Stream.Reader = undefined,
    writer: net.Stream.Writer = undefined,
    frames: ws.Reader = .{ .role = .client },

    fn connect(self: *Client, port: u16, headers: []const std.http.Header) !void {
        const address: net.IpAddress = .{ .ip4 = .loopback(port) };
        self.* = .{ .stream = try address.connect(io, .{ .mode = .stream }) };
        self.reader = self.stream.reader(io, &self.in_buf);
        self.writer = self.stream.writer(io, &self.out_buf);
        var nonce: [16]u8 = undefined;
        io.random(&nonce);
        var host: [32]u8 = undefined;
        try ws.handshake.client(&self.reader.interface, &self.writer.interface, try std.fmt.bufPrint(&host, "127.0.0.1:{d}", .{port}), "/", nonce, headers);
    }

    fn close(self: *Client) void {
        self.frames.deinit(testing.allocator);
        self.stream.close(io);
    }

    fn put(self: *Client, op: ws.Opcode, fin: bool, payload: []const u8) !void {
        var key: [4]u8 = undefined;
        io.random(&key);
        try ws.frame.write(&self.writer.interface, op, fin, payload, key);
        try self.writer.interface.flush();
    }

    fn next(self: *Client) !ws.Reader.Event {
        return self.frames.next(testing.allocator, &self.reader.interface);
    }
};

const auth = [_]std.http.Header{.{ .name = "X-Claude-Code-Ide-Authorization", .value = token }};

test "gui agent socket: a client with the token heard and answered, others refused, one gone told" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const base: agent_socket.Base = .{ .io = io };
    const st = agent_socket.starter(&base);
    const e = try st.start(st.ctx, testing.allocator, "", token, null);
    defer e.close();
    try testing.expect(e.port >= agent_socket.first_port and e.port < agent_socket.end_port);

    // no token, a wrong one, a web page's
    var stranger: Client = undefined;
    try testing.expectError(error.Refused, stranger.connect(e.port, &.{}));
    stranger.close();
    try testing.expectError(error.Refused, stranger.connect(e.port, &.{.{ .name = "X-Claude-Code-Ide-Authorization", .value = "00000000000000000000000000000000" }}));
    stranger.close();
    try testing.expectError(error.Refused, stranger.connect(e.port, &(auth ++ [_]std.http.Header{.{ .name = "Origin", .value = "https://example.com" }})));
    stranger.close();

    var c: Client = undefined;
    try c.connect(e.port, &auth);
    // a message in two fragments with a ping between, and a large one
    try c.put(.text, false, "{\"a\":");
    try c.put(.ping, true, "hi");
    try c.put(.continuation, true, "1}");
    const big = try arena.alloc(u8, 300_000);
    @memset(big, 'x');
    big[0] = '"';
    big[big.len - 1] = '"';
    try c.put(.text, true, big);
    try testing.expectEqualStrings("hi", (try c.next()).pong);
    var events: std.ArrayList(Event) = .empty;
    try waitFor(e, arena, &events, 2);
    try testing.expectEqual(@as(usize, 2), events.items.len);
    try testing.expectEqualStrings("{\"a\":1}", events.items[0].message.body);
    try testing.expectEqual(big.len, events.items[1].message.body.len);
    const conn = events.items[0].message.conn;

    // answered, unmasked, a large one too
    try e.send(conn, "{\"ok\":true}");
    try e.send(conn, big);
    try testing.expectEqualStrings("{\"ok\":true}", (try c.next()).text);
    try testing.expectEqual(big.len, (try c.next()).text.len);

    // a second client, gone without a close; the first closes
    var other: Client = undefined;
    try other.connect(e.port, &auth);
    try other.put(.text, true, "{}");
    events.clearRetainingCapacity();
    try waitFor(e, arena, &events, 1);
    other.close();
    events.clearRetainingCapacity();
    try waitFor(e, arena, &events, 1);
    try testing.expect(events.items[0] == .closed);
    try ws.frame.writeClose(&c.writer.interface, ws.frame.close_normal, "done", [4]u8{ 1, 2, 3, 4 });
    try c.writer.interface.flush();
    try testing.expectEqual(ws.frame.close_normal, (try c.next()).close.code);
    events.clearRetainingCapacity();
    try waitFor(e, arena, &events, 1);
    try testing.expectEqual(conn, events.items[0].closed);
    c.close();
}

test "gui agent socket: closed with a client connected and one that sent nothing" {
    const base: agent_socket.Base = .{ .io = io };
    const st = agent_socket.starter(&base);
    const e = try st.start(st.ctx, testing.allocator, "", token, null);
    var c: Client = undefined;
    try c.connect(e.port, &auth);
    defer c.close();
    const silent = try (net.IpAddress{ .ip4 = .loopback(e.port) }).connect(io, .{ .mode = .stream });
    defer silent.close(io);
    try io.sleep(.fromMilliseconds(50), .awake);
    e.close();
    // the connection was closed on the client
    _ = c.next() catch return;
    return error.TestUnexpectedResult;
}
