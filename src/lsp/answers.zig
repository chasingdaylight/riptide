//! The answers to a server's requests: an empty configuration, null for
//! the rest a client may be asked (`window/workDoneProgress/create`,
//! `client/registerCapability`), and its edits (`workspace/applyEdit`)
//! kept in `Server.asked` for the caller to make and answer.

const std = @import("std");
const lsp = @import("rstd").lsp;
const Server = @import("Server.zig");

const Allocator = std.mem.Allocator;
const Value = std.json.Value;
const jsonrpc = lsp.jsonrpc;

/// Answers request `id`, or keeps its edits; whether `arena`, which holds
/// the message, is kept with them.
pub fn answer(self: *Server, arena: *std.heap.ArenaAllocator, id: jsonrpc.Id, method: []const u8, params: ?Value) Allocator.Error!bool {
    const gpa = self.gpa;
    if (std.mem.eql(u8, method, "workspace/applyEdit")) {
        const o = if (params) |p| if (p == .object) p.object else null else null;
        const edit = if (o) |x| x.get("edit") else null;
        const edits = lsp.navigation.workspaceEdit(arena.allocator(), edit orelse .null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadParams => null,
        };
        // edits that cannot be read are not made, and the server is told
        if (edit == null or edits == null) {
            try self.answerEdit(id, false, "the edit could not be read");
            return false;
        }
        const label = if (o) |x| if (x.get("label")) |l| if (l == .string) l.string else "" else "" else "";
        try self.asked.append(gpa, .{ .arena = arena.*, .id = id, .label = label, .edits = edits orelse &.{} });
        return true;
    }
    if (std.mem.eql(u8, method, "workspace/configuration")) {
        // a null for each item asked for: no settings
        const n = if (params) |p| switch (p) {
            .object => |o| if (o.get("items")) |items| switch (items) {
                .array => |a| a.items.len,
                else => 0,
            } else 0,
            else => 0,
        } else 0;
        const nulls = try gpa.alloc(?u8, n);
        defer gpa.free(nulls);
        @memset(nulls, null);
        try self.send(try std.json.Stringify.valueAlloc(gpa, .{ .jsonrpc = "2.0", .id = id, .result = nulls }, .{}));
        return false;
    }
    const known = [_][]const u8{ "window/workDoneProgress/create", "client/registerCapability", "client/unregisterCapability", "window/showMessageRequest" };
    for (known) |k| if (std.mem.eql(u8, method, k)) {
        try self.send(try jsonrpc.response(gpa, id, null));
        return false;
    };
    try self.send(try jsonrpc.errorResponse(gpa, id, jsonrpc.method_not_found, method));
    return false;
}
