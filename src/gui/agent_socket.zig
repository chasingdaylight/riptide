//! Claude Code's `ide` endpoint as the window makes it (#464): a WebSocket
//! server on `127.0.0.1` alone, on a random port from 10000 to 49151 (VS
//! Code's extension takes one from 10000 up), framed by `rstd.websocket`.
//! An upgrade is refused unless its `X-Claude-Code-Ide-Authorization` is
//! the token
//! (compared in constant time), and refused when it has an `Origin`, as a
//! web page's always does. Each connection is a task of `io`'s with a
//! writer task of its own, so that a client that does not read holds up no
//! one; closing the endpoint cancels them.
const std = @import("std");
const rstd = @import("rstd");
const ide = @import("../ide/__root__.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const net = Io.net;
const Endpoint = ide.agents.Endpoint;
const Wake = ide.terminal.Wake;
const ws = rstd.websocket;

/// The header that carries the token.
pub const token_header = "x-claude-code-ide-authorization";

/// The ports tried: from VS Code's extension's first, up to Windows'
/// dynamic range, where its excluded port ranges mostly lie (#528).
pub const first_port = 10000;
pub const end_port = 49152;
const tries = 32;

/// What endpoints start with: the `io` their tasks run on.
pub const Base = struct { io: Io };

/// The starter of endpoints on `base`, which outlives them.
pub fn starter(base: *const Base) Endpoint.Starter {
    return .{ .ctx = @constCast(base), .start = start };
}

const Conn = struct {
    owner: *Socket,
    id: u32,
    stream: net.Stream,
    task: Io.Future(void) = undefined,
    /// Frames waiting to be written; under the owner's `mutex`.
    out: std.ArrayList(u8) = .empty,
    /// Set once the upgrade is accepted, for `send`; under the owner's `mutex`.
    open: bool = false,
    /// Set when the writer is to end; under the owner's `mutex`.
    closing: bool = false,
    /// Set as the task ends; under the owner's `mutex`.
    done: bool = false,
    ready: Io.Condition = .init,
};

const Socket = struct {
    gpa: Allocator,
    io: Io,
    server: net.Server,
    token: [32]u8,
    wake: ?Wake,
    acceptor: Io.Future(void) = undefined,
    mutex: Io.Mutex = .init,
    /// Changed by the accepting task alone; under `mutex`.
    conns: std.ArrayList(*Conn) = .empty,
    /// Under `mutex`; bodies in `gpa`.
    events: std.ArrayList(Endpoint.Event) = .empty,
    next_id: u32 = 1,

    fn acceptAll(self: *Socket) void {
        while (true) {
            const stream = self.server.accept(self.io) catch |err| switch (err) {
                error.ConnectionAborted, error.BlockedByFirewall, error.WouldBlock => continue,
                else => return,
            };
            self.add(stream) catch stream.close(self.io);
            self.reap();
        }
    }

    fn add(self: *Socket, stream: net.Stream) (Allocator.Error || Io.ConcurrentError)!void {
        const conn = try self.gpa.create(Conn);
        errdefer self.gpa.destroy(conn);
        conn.* = .{ .owner = self, .id = self.next_id, .stream = stream };
        self.next_id += 1;
        self.mutex.lockUncancelable(self.io);
        const kept = self.conns.append(self.gpa, conn);
        self.mutex.unlock(self.io);
        try kept;
        conn.task = self.io.concurrent(serve, .{conn}) catch |err| {
            self.mutex.lockUncancelable(self.io);
            _ = self.conns.pop();
            self.mutex.unlock(self.io);
            return err;
        };
    }

    /// Frees the connections whose tasks ended.
    fn reap(self: *Socket) void {
        var i: usize = 0;
        while (true) {
            self.mutex.lockUncancelable(self.io);
            while (i < self.conns.items.len and !self.conns.items[i].done) i += 1;
            const conn = if (i < self.conns.items.len) self.conns.swapRemove(i) else null;
            self.mutex.unlock(self.io);
            end(conn orelse return, false);
        }
    }

    fn push(self: *Socket, ev: Endpoint.Event) void {
        self.mutex.lockUncancelable(self.io);
        const kept = self.events.append(self.gpa, ev);
        self.mutex.unlock(self.io);
        kept catch freeEvent(self.gpa, ev);
        if (self.wake) |w| w.func(w.ctx);
    }

    /// The status to refuse `req` with, null where it may upgrade.
    fn refusal(self: *const Socket, req: *const std.http.Server.Request) ?std.http.Status {
        if (ws.handshake.header(req, "origin") != null) return .forbidden;
        const given = ws.handshake.header(req, token_header) orelse return .unauthorized;
        if (given.len != self.token.len or !std.crypto.timing_safe.eql([32]u8, given[0..32].*, self.token)) return .unauthorized;
        if (ws.handshake.upgradeKey(req) == null) return .bad_request;
        return null;
    }
};

/// A connection's task: the upgrade, then its messages until it closes.
fn serve(conn: *Conn) void {
    const self = conn.owner;
    var in_buf: [64 << 10]u8 = undefined;
    var out_buf: [4096]u8 = undefined;
    var reader = conn.stream.reader(self.io, &in_buf);
    var writer = conn.stream.writer(self.io, &out_buf);
    var writer_task: ?Io.Future(void) = null;
    defer {
        // the writer stopped, even mid-write, then the socket closed
        if (writer_task) |*t| t.cancel(self.io);
        self.mutex.lockUncancelable(self.io);
        conn.stream.close(self.io);
        const was_open = conn.open;
        const id = conn.id;
        conn.done = true;
        self.mutex.unlock(self.io);
        // freed by the accepting task from here
        if (was_open) self.push(.{ .closed = id });
    }
    var http: std.http.Server = .init(&reader.interface, &writer.interface);
    var req = http.receiveHead() catch return;
    if (self.refusal(&req)) |status| {
        req.respond("", .{ .status = status, .keep_alive = false }) catch {};
        return;
    }
    var upgraded = req.respondWebSocket(.{ .key = ws.handshake.upgradeKey(&req) orelse return }) catch return;
    upgraded.flush() catch return;
    self.mutex.lockUncancelable(self.io);
    conn.open = true;
    self.mutex.unlock(self.io);
    writer_task = self.io.concurrent(writeAll, .{conn}) catch return;

    var frames: ws.Reader = .{ .role = .server };
    defer frames.deinit(self.gpa);
    while (true) {
        const ev = frames.next(self.gpa, &reader.interface) catch |err| {
            if (ws.Reader.closeCode(err)) |code| closeWith(conn, &writer_task, &writer.interface, code);
            return;
        };
        switch (ev) {
            .text => |t| {
                const body = self.gpa.dupe(u8, t) catch return;
                self.push(.{ .message = .{ .conn = conn.id, .body = body } });
            },
            .ping => |p| queue(conn, .pong, p) catch return,
            .binary, .pong => {},
            .close => |c| {
                closeWith(conn, &writer_task, &writer.interface, c.code orelse ws.frame.close_normal);
                return;
            },
        }
    }
}

/// Ends the writer and answers a close with `code`, then the connection ends.
fn closeWith(conn: *Conn, writer_task: *?Io.Future(void), out: *Io.Writer, code: u16) void {
    if (writer_task.*) |*t| t.cancel(conn.owner.io);
    writer_task.* = null;
    ws.frame.writeClose(out, code, "", null) catch return;
    out.flush() catch {};
}

/// A frame of `payload` for the writer.
fn queue(conn: *Conn, op: ws.Opcode, payload: []const u8) Allocator.Error!void {
    const self = conn.owner;
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    return queueLocked(conn, op, payload);
}

/// `queue` with the owner's `mutex` held.
fn queueLocked(conn: *Conn, op: ws.Opcode, payload: []const u8) Allocator.Error!void {
    const self = conn.owner;
    if (conn.closing) return;
    var aw: Io.Writer.Allocating = .fromArrayList(self.gpa, &conn.out);
    defer conn.out = aw.toArrayList();
    ws.frame.write(&aw.writer, op, true, payload, null) catch return error.OutOfMemory;
    conn.ready.signal(self.io);
}

fn writeAll(conn: *Conn) void {
    const self = conn.owner;
    var buf: [16 << 10]u8 = undefined;
    var writer = conn.stream.writer(self.io, &buf);
    var chunk: std.ArrayList(u8) = .empty;
    defer chunk.deinit(self.gpa);
    while (true) {
        self.mutex.lockUncancelable(self.io);
        while (conn.out.items.len == 0 and !conn.closing) conn.ready.wait(self.io, &self.mutex) catch {
            self.mutex.unlock(self.io);
            return;
        };
        if (conn.closing) {
            self.mutex.unlock(self.io);
            return;
        }
        std.mem.swap(std.ArrayList(u8), &chunk, &conn.out);
        self.mutex.unlock(self.io);
        writer.interface.writeAll(chunk.items) catch return stop(conn);
        writer.interface.flush() catch return stop(conn);
        chunk.clearRetainingCapacity();
    }
}

/// What waits to be written is dropped, and no more is taken.
fn stop(conn: *Conn) void {
    const self = conn.owner;
    self.mutex.lockUncancelable(self.io);
    conn.closing = true;
    conn.out.clearRetainingCapacity();
    self.mutex.unlock(self.io);
}

/// Waits for `conn`'s task, canceling it first if `cancel`, and frees it,
/// once it is out of the list.
fn end(conn: *Conn, cancel: bool) void {
    const self = conn.owner;
    if (cancel) conn.task.cancel(self.io) else conn.task.await(self.io);
    conn.out.deinit(self.gpa);
    self.gpa.destroy(conn);
}

fn start(ctx: ?*anyopaque, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) Endpoint.Started {
    return .of(open(ctx, gpa, name, token, wake));
}

fn open(ctx: ?*anyopaque, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) Endpoint.StartError!Endpoint {
    _ = name;
    const base: *const Base = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
    if (token.len != 32) return error.CannotStart;
    var server = listen(base.io) orelse return error.CannotStart;
    errdefer server.deinit(base.io);
    const self = try gpa.create(Socket);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = base.io, .server = server, .token = token[0..32].*, .wake = wake };
    self.acceptor = base.io.concurrent(Socket.acceptAll, .{self}) catch return error.CannotStart;
    return .{ .ctx = self, .vtable = &vtable, .port = self.server.socket.address.getPort() };
}

/// A server on the loopback at a random port in `first_port..end_port`;
/// null where none could be had.
fn listen(io: Io) ?net.Server {
    for (0..tries) |_| {
        var r: [2]u8 = undefined;
        io.random(&r);
        const port: u16 = @intCast(first_port + @as(u32, std.mem.readInt(u16, &r, .little)) % (end_port - first_port));
        const address: net.IpAddress = .{ .ip4 = .loopback(port) };
        return address.listen(io, .{}) catch |err| switch (err) {
            // Zig 0.17.1 reports a port in an excluded range as Unexpected (#528).
            error.AddressInUse, error.AccessDenied, error.Unexpected => continue,
            else => return null,
        };
    }
    return null;
}

const vtable: Endpoint.VTable = .{ .take = take, .send = send, .close = close };

fn socketOf(ctx: *anyopaque) *Socket {
    return @ptrCast(@alignCast(ctx));
}

fn take(ctx: *anyopaque, arena: Allocator, out: *std.ArrayList(Endpoint.Event)) bool {
    moveEvents(ctx, arena, out) catch return false;
    return true;
}

/// Moves the events into `arena`.
fn moveEvents(ctx: *anyopaque, arena: Allocator, out: *std.ArrayList(Endpoint.Event)) Allocator.Error!void {
    const self = socketOf(ctx);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    defer {
        for (self.events.items) |ev| freeEvent(self.gpa, ev);
        self.events.clearRetainingCapacity();
    }
    try out.ensureUnusedCapacity(arena, self.events.items.len);
    for (self.events.items) |ev| out.appendAssumeCapacity(switch (ev) {
        .message => |m| .{ .message = .{ .conn = m.conn, .body = try arena.dupe(u8, m.body) } },
        .closed => ev,
    });
}

fn freeEvent(gpa: Allocator, ev: Endpoint.Event) void {
    switch (ev) {
        .message => |m| gpa.free(m.body),
        .closed => {},
    }
}

fn send(ctx: *anyopaque, conn_id: u32, body: []const u8) bool {
    sendTo(ctx, conn_id, body) catch return false;
    return true;
}

/// Queues `body` for the client of `conn_id`, under the lock that keeps
/// the accepting task from freeing it meanwhile.
fn sendTo(ctx: *anyopaque, conn_id: u32, body: []const u8) Allocator.Error!void {
    const self = socketOf(ctx);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    for (self.conns.items) |c| if (c.id == conn_id and c.open) return queueLocked(c, .text, body);
}

fn close(ctx: *anyopaque) void {
    const self = socketOf(ctx);
    self.acceptor.cancel(self.io);
    // no one changes the list now
    for (self.conns.items) |c| end(c, true);
    self.conns.deinit(self.gpa);
    for (self.events.items) |ev| freeEvent(self.gpa, ev);
    self.events.deinit(self.gpa);
    self.server.deinit(self.io);
    self.gpa.destroy(self);
}

test {
    _ = @import("_test/agent_socket.zig");
}
