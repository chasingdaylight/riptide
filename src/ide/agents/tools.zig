//! The tools RIPTIDE's MCP server offers its agents, and their answers:
//! the editor's (#461), the debugger's state (#462) and its control
//! (#463).
const std = @import("std");
const rstd = @import("rstd");
const control_tools = @import("control_tools.zig");
const debug_tools = @import("debug_tools.zig");
const editor_tools = @import("editor_tools.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Server = rstd.mcp.Server;
const Value = std.json.Value;

/// A tool's answer: JSON text, or an error the model reads; `more` texts
/// after it, each a content of its own.
pub const Answer = struct { text: []const u8, is_error: bool = false, more: []const []const u8 = &.{} };

/// What a tool says to a call: its answer; or to be asked again at the
/// next frame, as what the engine has not read yet may be there then; or
/// to wait, without a limit, for the user's answer to RIPTIDE's question.
pub const Reply = union(enum) { answer: Answer, later, asking };

/// A call as a tool is given it: `last` where it cannot wait any longer
/// for what the engine has not read yet, and answers with what there is;
/// `serial` the server's number for it, which the user's question keeps.
pub const Request = struct { call: Server.Call, last: bool = true, serial: u64 = 0 };

/// Answers a call to one of a list's tools, on the interface's thread at
/// the end of a frame's build.
pub const AnswerFn = *const fn (fr: *Frame, arena: Allocator, req: Request) Allocator.Error!Reply;

pub const list = editor_tools.list ++ debug_tools.list ++ control_tools.list;

pub fn answer(fr: *Frame, arena: Allocator, req: Request) Allocator.Error!Reply {
    if (try editor_tools.answer(fr, arena, req.call)) |a| return .{ .answer = a };
    if (try debug_tools.answer(fr, arena, req)) |r| return r;
    if (try control_tools.answer(fr, arena, req)) |r| return r;
    return fail(try arena.print("No tool {s}", .{req.call.name}));
}

pub fn json(arena: Allocator, value: anytype) Allocator.Error!Reply {
    return .{ .answer = .{ .text = try std.json.Stringify.valueAlloc(arena, value, .{ .emit_null_optional_fields = false }) } };
}

pub fn fail(text: []const u8) Reply {
    return .{ .answer = .{ .text = text, .is_error = true } };
}

/// A call's arguments as read; the first of the wrong type kept.
pub const Args = struct {
    v: ?Value,
    bad: ?struct { name: []const u8, want: []const u8 } = null,

    pub fn uint(self: *Args, name: []const u8) ?u64 {
        const got = Server.field(self.v, name) orelse return null;
        if (got == .integer and got.integer >= 0) return @intCast(got.integer);
        if (self.bad == null) self.bad = .{ .name = name, .want = "a whole number from 0" };
        return null;
    }

    pub fn string(self: *Args, name: []const u8) ?[]const u8 {
        const got = Server.field(self.v, name) orelse return null;
        if (got == .string) return got.string;
        if (self.bad == null) self.bad = .{ .name = name, .want = "a string" };
        return null;
    }

    pub fn boolean(self: *Args, name: []const u8) ?bool {
        const got = Server.field(self.v, name) orelse return null;
        if (got == .bool) return got.bool;
        if (self.bad == null) self.bad = .{ .name = name, .want = "true or false" };
        return null;
    }

    /// The answer to arguments of the wrong type, if any.
    pub fn failure(self: *const Args, arena: Allocator) Allocator.Error!?Reply {
        const b = self.bad orelse return null;
        return fail(try arena.print("{s} is {s}", .{ b.name, b.want }));
    }
};
