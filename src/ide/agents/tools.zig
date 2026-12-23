//! The tools RIPTIDE's MCP server offers its agents, and their answers.
//! The editor's (#461) and the debugger's (#462, #463) are added here.
const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Tool = rstd.mcp.Server.Tool;

/// A tool's answer: JSON text, or an error the model reads.
pub const Answer = struct { text: []const u8, is_error: bool = false };

/// Answers a call to one of a list's tools, on the interface's thread.
pub const AnswerFn = *const fn (fr: *Frame, arena: Allocator, call: rstd.mcp.Server.Call) Allocator.Error!Answer;

pub const list = [_]Tool{};

pub fn answer(fr: *Frame, arena: Allocator, call: rstd.mcp.Server.Call) Allocator.Error!Answer {
    _ = fr;
    return .{ .text = try arena.print("No tool {s}", .{call.name}), .is_error = true };
}
