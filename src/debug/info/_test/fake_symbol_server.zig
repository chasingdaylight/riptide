//! A symbol server on the loopback for the tests (#387): it serves one
//! file at one path and answers 404 to the rest, noting every path asked
//! for. Nothing is downloaded from elsewhere.

const std = @import("std");

const testing = std.testing;
const io = testing.io;
const net = std.Io.net;

pub const Server = struct {
    server: net.Server,
    thread: std.Thread = undefined,
    /// The path served, as requested (`/PREFIX/NAME/ID/NAME`); a `*` in it
    /// stands for any text without a slash.
    path: []const u8,
    body: []const u8,
    mutex: std.Io.Mutex = .init,
    /// The paths asked for, in order.
    asked: std.ArrayList([]const u8) = .empty,
    stop: std.atomic.Value(bool) = .init(false),

    /// Listens on a port of its own and answers on a thread until `deinit`.
    pub fn start(s: *Server, path: []const u8, body: []const u8) !void {
        const address = try net.IpAddress.parseIp4("127.0.0.1", 0);
        s.* = .{ .server = try address.listen(io, .{ .reuse_address = true }), .path = path, .body = body };
        errdefer s.server.deinit(io);
        s.thread = try std.Thread.spawn(.{}, run, .{s});
    }

    /// Ends the thread with a last connection of its own.
    pub fn deinit(s: *Server) void {
        s.stop.store(true, .release);
        if (s.server.socket.address.connect(io, .{ .mode = .stream })) |stream| stream.close(io) else |_| s.server.socket.close(io);
        s.thread.join();
        s.server.deinit(io);
        for (s.asked.items) |p| testing.allocator.free(p);
        s.asked.deinit(testing.allocator);
    }

    pub fn port(s: *const Server) u16 {
        return s.server.socket.address.getPort();
    }

    /// `http://127.0.0.1:PORT/PREFIX`, in `arena`.
    pub fn url(s: *const Server, arena: std.mem.Allocator, prefix: []const u8) ![]const u8 {
        return arena.print("http://127.0.0.1:{d}/{s}", .{ s.port(), prefix });
    }

    /// How many requests came.
    pub fn count(s: *Server) usize {
        s.mutex.lockUncancelable(io);
        defer s.mutex.unlock(io);
        return s.asked.items.len;
    }

    fn run(s: *Server) void {
        while (true) {
            const stream = s.server.accept(io) catch return;
            defer stream.close(io);
            if (s.stop.load(.acquire)) return;
            s.answer(stream) catch {};
        }
    }

    fn answer(s: *Server, stream: net.Stream) !void {
        var read_buf: [4096]u8 = undefined;
        var reader = stream.reader(io, &read_buf);
        const line = try reader.interface.takeDelimiterExclusive('\n');
        var parts = std.mem.splitScalar(u8, line, ' ');
        _ = parts.next();
        const path = parts.next() orelse "/";
        {
            s.mutex.lockUncancelable(io);
            defer s.mutex.unlock(io);
            try s.asked.append(testing.allocator, try testing.allocator.dupe(u8, path));
        }
        // the rest of the request's head
        while (true) {
            const h = try reader.interface.takeDelimiterInclusive('\n');
            if (std.mem.trim(u8, h, "\r\n").len == 0) break;
        }
        var write_buf: [4096]u8 = undefined;
        var writer = stream.writer(io, &write_buf);
        const w = &writer.interface;
        if (matches(s.path, path)) {
            try w.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n", .{s.body.len});
            try w.writeAll(s.body);
        } else {
            try w.writeAll("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        }
        try w.flush();
    }
};

/// Whether `path` is `pattern`, whose one `*` stands for text without a slash.
fn matches(pattern: []const u8, path: []const u8) bool {
    const star = std.mem.findScalar(u8, pattern, '*') orelse return std.mem.eql(u8, pattern, path);
    const head = pattern[0..star];
    const tail = pattern[star + 1 ..];
    if (path.len < head.len + tail.len or !std.mem.startsWith(u8, path, head) or !std.mem.endsWith(u8, path, tail)) return false;
    return std.mem.findScalar(u8, path[head.len .. path.len - tail.len], '/') == null;
}
