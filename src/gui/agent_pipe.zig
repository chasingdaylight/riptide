//! RIPTIDE's MCP endpoint as the window makes it (#460): a named pipe that
//! only the user can open and that refuses remote clients
//! (`rstd.windows.pipe`). A thread takes the clients; each has a reader,
//! which refuses a client whose first line is not the token (compared in
//! constant time) and then gathers its messages, and a writer, so that a
//! client that does not read holds up no one.
const std = @import("std");
const rstd = @import("rstd");
const ide = @import("../ide/__root__.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Endpoint = ide.agents.Endpoint;
const Wake = ide.terminal.Wake;
const pipe = rstd.windows.pipe;
const Lines = rstd.mcp.Lines;

/// What endpoints start with: the `io` their threads lock with.
pub const Base = struct { io: Io };

/// The starter of endpoints on `base`, which outlives them.
pub fn starter(base: *const Base) Endpoint.Starter {
    return .{ .ctx = @constCast(base), .start = start };
}

const Conn = struct {
    owner: *Pipe,
    id: u32,
    c: pipe.Connection,
    reader: std.Thread = undefined,
    writer: std.Thread = undefined,
    /// What waits to be written; under the owner's `mutex`.
    out: std.ArrayList(u8) = .empty,
    /// Set when the writer is to end; under the owner's `mutex`.
    closing: bool = false,
    /// Set as the reader ends; under the owner's `mutex`.
    done: bool = false,
    /// Signaled when there is something to write, and at `closing`.
    ready: Io.Condition = .init,
};

const Pipe = struct {
    gpa: Allocator,
    io: Io,
    server: *pipe.Server,
    token: [32]u8,
    wake: ?Wake,
    acceptor: std.Thread = undefined,
    mutex: Io.Mutex = .init,
    /// Changed by the accepting thread alone; under `mutex`.
    conns: std.ArrayList(*Conn) = .empty,
    /// Under `mutex`; bodies in `gpa`.
    events: std.ArrayList(Endpoint.Event) = .empty,
    next_id: u32 = 1,

    fn acceptAll(self: *Pipe) void {
        while (true) {
            const c = (self.server.accept() catch return) orelse return;
            self.add(c) catch c.close();
            self.reap();
        }
    }

    fn add(self: *Pipe, c: pipe.Connection) (Allocator.Error || std.Thread.SpawnError)!void {
        const conn = try self.gpa.create(Conn);
        errdefer self.gpa.destroy(conn);
        conn.* = .{ .owner = self, .id = self.next_id, .c = c };
        self.next_id += 1;
        conn.writer = try std.Thread.spawn(.{}, writeAll, .{conn});
        errdefer {
            endWriter(conn);
            conn.writer.join();
        }
        self.mutex.lockUncancelable(self.io);
        const kept = self.conns.append(self.gpa, conn);
        self.mutex.unlock(self.io);
        try kept;
        conn.reader = std.Thread.spawn(.{}, readAll, .{conn}) catch |err| {
            self.mutex.lockUncancelable(self.io);
            _ = self.conns.pop();
            self.mutex.unlock(self.io);
            return err;
        };
    }

    /// Ends the connections whose clients went.
    fn reap(self: *Pipe) void {
        var i: usize = 0;
        while (true) {
            self.mutex.lockUncancelable(self.io);
            while (i < self.conns.items.len and !self.conns.items[i].done) i += 1;
            const conn = if (i < self.conns.items.len) self.conns.swapRemove(i) else null;
            self.mutex.unlock(self.io);
            end(conn orelse return);
        }
    }

    fn push(self: *Pipe, ev: Endpoint.Event) void {
        self.mutex.lockUncancelable(self.io);
        const kept = self.events.append(self.gpa, ev);
        self.mutex.unlock(self.io);
        kept catch freeEvent(self.gpa, ev);
        if (self.wake) |w| w.func(w.ctx);
    }
};

fn readAll(conn: *Conn) void {
    const self = conn.owner;
    var lines: Lines = .{};
    defer lines.deinit(self.gpa);
    var known = false;
    var buf: [8192]u8 = undefined;
    read: while (true) {
        const n = conn.c.read(&buf) catch break;
        lines.feed(self.gpa, buf[0..n]) catch break;
        while (lines.next()) |line| {
            if (!known) {
                if (line.len != self.token.len or !std.crypto.timing_safe.eql([32]u8, line[0..32].*, self.token)) break :read;
                known = true;
                continue;
            }
            const body = self.gpa.dupe(u8, line) catch break :read;
            self.push(.{ .message = .{ .conn = conn.id, .body = body } });
        }
    }
    // a client refused or gone: what waits to be written is dropped, and
    // the pipe closed, so that the client sees it
    conn.c.cancel();
    endWriter(conn);
    conn.writer.join();
    self.mutex.lockUncancelable(self.io);
    conn.c.close();
    conn.done = true;
    self.mutex.unlock(self.io);
    if (known) self.push(.{ .closed = conn.id });
}

fn writeAll(conn: *Conn) void {
    const self = conn.owner;
    var chunk: std.ArrayList(u8) = .empty;
    defer chunk.deinit(self.gpa);
    while (true) {
        self.mutex.lockUncancelable(self.io);
        while (conn.out.items.len == 0 and !conn.closing) conn.ready.waitUncancelable(self.io, &self.mutex);
        if (conn.closing) {
            self.mutex.unlock(self.io);
            return;
        }
        std.mem.swap(std.ArrayList(u8), &chunk, &conn.out);
        self.mutex.unlock(self.io);
        conn.c.writeAll(chunk.items) catch {
            endWriter(conn);
            return;
        };
        chunk.clearRetainingCapacity();
    }
}

fn endWriter(conn: *Conn) void {
    const self = conn.owner;
    self.mutex.lockUncancelable(self.io);
    conn.closing = true;
    conn.out.clearRetainingCapacity();
    conn.ready.broadcast(self.io);
    self.mutex.unlock(self.io);
}

/// Ends `conn`'s reader, which ends its writer and closes the pipe, and
/// frees it, once it is out of the list.
fn end(conn: *Conn) void {
    const self = conn.owner;
    const gpa = self.gpa;
    // again until it ends, as a reader between two reads misses a cancel
    while (true) {
        self.mutex.lockUncancelable(self.io);
        const done = conn.done;
        if (!done) conn.c.cancel();
        self.mutex.unlock(self.io);
        if (done) break;
        self.io.sleep(.fromMilliseconds(5), .awake) catch {};
    }
    conn.reader.join();
    conn.out.deinit(gpa);
    gpa.destroy(conn);
}

fn start(ctx: ?*anyopaque, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) Endpoint.Started {
    return .of(open(ctx, gpa, name, token, wake));
}

fn open(ctx: ?*anyopaque, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) Endpoint.StartError!Endpoint {
    const base: *const Base = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
    if (token.len != 32) return error.CannotStart;
    const server = pipe.Server.create(gpa, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.CannotStart,
    };
    errdefer server.destroy(gpa);
    const self = try gpa.create(Pipe);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = base.io, .server = server, .token = token[0..32].*, .wake = wake };
    self.acceptor = std.Thread.spawn(.{}, Pipe.acceptAll, .{self}) catch return error.CannotStart;
    return .{ .ctx = self, .vtable = &vtable };
}

const vtable: Endpoint.VTable = .{ .take = take, .send = send, .close = close };

fn pipeOf(ctx: *anyopaque) *Pipe {
    return @ptrCast(@alignCast(ctx));
}

fn take(ctx: *anyopaque, arena: Allocator, out: *std.ArrayList(Endpoint.Event)) bool {
    moveEvents(ctx, arena, out) catch return false;
    return true;
}

/// Moves the events into `arena`; dropped if it is out of memory.
fn moveEvents(ctx: *anyopaque, arena: Allocator, out: *std.ArrayList(Endpoint.Event)) Allocator.Error!void {
    const self = pipeOf(ctx);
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

fn sendTo(ctx: *anyopaque, conn_id: u32, body: []const u8) Allocator.Error!void {
    const self = pipeOf(ctx);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    for (self.conns.items) |c| {
        if (c.id != conn_id) continue;
        if (c.closing) return;
        try c.out.ensureUnusedCapacity(self.gpa, body.len + 1);
        c.out.appendSliceAssumeCapacity(body);
        c.out.appendAssumeCapacity('\n');
        c.ready.signal(self.io);
        return;
    }
}

fn close(ctx: *anyopaque) void {
    const self = pipeOf(ctx);
    self.server.stop();
    self.acceptor.join();
    // no one changes the list now
    for (self.conns.items) |c| end(c);
    self.conns.deinit(self.gpa);
    for (self.events.items) |ev| freeEvent(self.gpa, ev);
    self.events.deinit(self.gpa);
    self.server.destroy(self.gpa);
    self.gpa.destroy(self);
}

test {
    _ = @import("_test/agent_pipe.zig");
}
