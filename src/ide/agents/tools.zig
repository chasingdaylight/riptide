//! The tools RIPTIDE's MCP server offers its agents, and their answers:
//! the editor's (#461) and the debugger's state (#462); its control
//! (#463) comes after.
const std = @import("std");
const rstd = @import("rstd");
const debug_tools = @import("debug_tools.zig");
const editor_tools = @import("editor_tools.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Tool = rstd.mcp.Server.Tool;

/// A tool's answer: JSON text, or an error the model reads.
pub const Answer = struct { text: []const u8, is_error: bool = false };

/// A call as a tool is given it: `last` where it cannot wait any longer
/// for what the engine has not read yet, and answers with what there is.
pub const Request = struct { call: rstd.mcp.Server.Call, last: bool = true };

/// Answers a call to one of a list's tools, on the interface's thread at
/// the end of a frame's build; null to be asked again at the next frame.
pub const AnswerFn = *const fn (fr: *Frame, arena: Allocator, req: Request) Allocator.Error!?Answer;

pub const list = editor_tools.list ++ debug_tools.list;

pub fn answer(fr: *Frame, arena: Allocator, req: Request) Allocator.Error!?Answer {
    if (try editor_tools.answer(fr, arena, req.call)) |a| return a;
    if (try debug_tools.answer(fr, arena, req)) |o| return switch (o) {
        .answer => |a| a,
        .later => null,
    };
    return .{ .text = try arena.print("No tool {s}", .{req.call.name}), .is_error = true };
}
