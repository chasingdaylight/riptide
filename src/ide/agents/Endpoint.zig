//! Where RIPTIDE's MCP server meets its clients: the window's named pipe
//! (`src/gui/agent_pipe.zig`), or a test's own. Its threads gather what the
//! clients send, a message a line, and the interface's thread takes it at
//! the next frame and answers by connection.
const std = @import("std");
const Wake = @import("../../project/Process.zig").Wake;

const Allocator = std.mem.Allocator;
const Endpoint = @This();

/// What happened at a connection, which is numbered from 1 in the order
/// clients came.
pub const Event = union(enum) {
    /// A message, without its line's end.
    message: struct { conn: u32, body: []const u8 },
    /// The client went; nothing more comes from it.
    closed: u32,
};

pub const VTable = struct {
    /// Moves what happened since the last call into `out`, in `arena`;
    /// false when out of memory.
    take: *const fn (ctx: *anyopaque, arena: Allocator, out: *std.ArrayList(Event)) bool,
    /// Sends one message to the client of `conn`, its line's end added;
    /// nothing if it went. False when out of memory.
    send: *const fn (ctx: *anyopaque, conn: u32, body: []const u8) bool,
    /// Ends every connection and the endpoint.
    close: *const fn (ctx: *anyopaque) void,
};

ctx: *anyopaque,
vtable: *const VTable,
/// The loopback port a socket's endpoint listens on; 0 for a pipe's.
port: u16 = 0,

pub fn take(self: Endpoint, arena: Allocator, out: *std.ArrayList(Event)) Allocator.Error!void {
    if (!self.vtable.take(self.ctx, arena, out)) return error.OutOfMemory;
}

pub fn send(self: Endpoint, conn: u32, body: []const u8) Allocator.Error!void {
    if (!self.vtable.send(self.ctx, conn, body)) return error.OutOfMemory;
}

pub fn close(self: Endpoint) void {
    self.vtable.close(self.ctx);
}

pub const StartError = Allocator.Error || error{CannotStart};

/// What opens an endpoint named `name` that takes clients sending `token`
/// as their first line, waking the window when something comes.
pub const Starter = struct {
    ctx: ?*anyopaque = null,
    start: *const fn (ctx: ?*anyopaque, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) Started,

    pub fn open(self: Starter, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) StartError!Endpoint {
        return switch (self.start(self.ctx, gpa, name, token, wake)) {
            .endpoint => |e| e,
            .out_of_memory => error.OutOfMemory,
            .cannot_start => error.CannotStart,
        };
    }
};

/// What a start gives. No function here returns an error: its number is
/// another one in a program compiled apart, as the window's may be.
pub const Started = union(enum) {
    endpoint: Endpoint,
    out_of_memory,
    cannot_start,

    pub fn of(result: StartError!Endpoint) Started {
        return .{ .endpoint = result catch |err| return switch (err) {
            error.OutOfMemory => .out_of_memory,
            error.CannotStart => .cannot_start,
        } };
    }
};
