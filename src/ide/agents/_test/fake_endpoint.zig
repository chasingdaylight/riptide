//! For the tests: an endpoint whose clients are the test, which gives what
//! they sent and keeps what the server sends back.

const std = @import("std");
const Endpoint = @import("../Endpoint.zig");
const Wake = @import("../../../project/Process.zig").Wake;

const Allocator = std.mem.Allocator;
const FakeEndpoint = @This();

gpa: Allocator,
name: []u8 = "",
token: []u8 = "",
starts: usize = 0,
/// The port the endpoint says it listens on.
port: u16 = 0,
closed: bool = false,
events: std.ArrayList(Endpoint.Event) = .empty,
bodies: std.ArrayList([]u8) = .empty,
sent: std.ArrayList(struct { conn: u32, body: []u8 }) = .empty,

pub fn deinit(self: *FakeEndpoint) void {
    self.gpa.free(self.name);
    self.gpa.free(self.token);
    for (self.bodies.items) |b| self.gpa.free(b);
    self.bodies.deinit(self.gpa);
    self.events.deinit(self.gpa);
    for (self.sent.items) |s| self.gpa.free(s.body);
    self.sent.deinit(self.gpa);
}

/// `body` sent by the client of `conn`.
pub fn message(self: *FakeEndpoint, conn: u32, body: []const u8) !void {
    const b = try self.gpa.dupe(u8, body);
    try self.bodies.append(self.gpa, b);
    try self.events.append(self.gpa, .{ .message = .{ .conn = conn, .body = b } });
}

/// The tool `name` called by the client of `conn` with the JSON `args`, as
/// request `id`.
pub fn callTool(self: *FakeEndpoint, conn: u32, id: u32, name: []const u8, args: []const u8) !void {
    var buf: [1024]u8 = undefined;
    try self.message(conn, try std.fmt.bufPrint(&buf, "{{\"jsonrpc\":\"2.0\",\"id\":{d},\"method\":\"tools/call\",\"params\":{{\"name\":\"{s}\",\"arguments\":{s}}}}}", .{ id, name, args }));
}

/// What the server sent last.
pub fn lastSent(self: *const FakeEndpoint) ![]const u8 {
    if (self.sent.items.len == 0) return error.NothingSent;
    return self.sent.items[self.sent.items.len - 1].body;
}

pub fn start(ctx: ?*anyopaque, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) Endpoint.Started {
    return .of(open(ctx, gpa, name, token, wake));
}

fn open(ctx: ?*anyopaque, gpa: Allocator, name: []const u8, token: []const u8, wake: ?Wake) Endpoint.StartError!Endpoint {
    _ = wake;
    const self: *FakeEndpoint = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
    self.starts += 1;
    self.name = try gpa.dupe(u8, name);
    self.token = try gpa.dupe(u8, token);
    return .{ .ctx = self, .vtable = &vtable, .port = self.port };
}

const vtable: Endpoint.VTable = .{ .take = take, .send = send, .close = close };

fn take(ctx: *anyopaque, arena: Allocator, out: *std.ArrayList(Endpoint.Event)) bool {
    moveEvents(ctx, arena, out) catch return false;
    return true;
}

fn moveEvents(ctx: *anyopaque, arena: Allocator, out: *std.ArrayList(Endpoint.Event)) Allocator.Error!void {
    const self: *FakeEndpoint = @ptrCast(@alignCast(ctx));
    try out.appendSlice(arena, self.events.items);
    self.events.clearRetainingCapacity();
}

fn send(ctx: *anyopaque, conn: u32, body: []const u8) bool {
    sendTo(ctx, conn, body) catch return false;
    return true;
}

fn sendTo(ctx: *anyopaque, conn: u32, body: []const u8) Allocator.Error!void {
    const self: *FakeEndpoint = @ptrCast(@alignCast(ctx));
    try self.sent.append(self.gpa, .{ .conn = conn, .body = try self.gpa.dupe(u8, body) });
}

fn close(ctx: *anyopaque) void {
    const self: *FakeEndpoint = @ptrCast(@alignCast(ctx));
    self.closed = true;
}
