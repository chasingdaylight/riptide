//! For the tests: an agent's tool called on a frame, as the server calls
//! it, and its answer read as JSON.

const std = @import("std");
const rstd = @import("rstd");
const frame_test = @import("../../_test/frame.zig");
const tools = @import("../tools.zig");

const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;
const Value = std.json.Value;

/// The tool `name`'s answer to the JSON `args`, null where it waits;
/// `last` as the server says it at the last try; an error where it asks
/// the user.
pub fn ask(f: *Fixture, a: Allocator, name: []const u8, args: ?[]const u8, last: bool) !?tools.Answer {
    return askOn(f, a, tools.answer, name, args, last, 0);
}

/// `ask` of a list's tool by its `answer`, as call `serial`.
pub fn askOn(f: *Fixture, a: Allocator, answer: tools.AnswerFn, name: []const u8, args: ?[]const u8, last: bool, serial: u64) !?tools.Answer {
    const arguments: ?Value = if (args) |text| try std.json.parseFromSliceLeaky(Value, a, text, .{}) else null;
    return switch (try answer(&f.frame, a, .{ .call = .{ .id = .{ .number = 1 }, .name = name, .arguments = arguments }, .last = last, .serial = serial })) {
        .answer => |ans| ans,
        .later => null,
        .asking => error.Asks,
    };
}

/// The tool `name`'s answer, read as JSON; an error where the tool says one.
pub fn call(f: *Fixture, a: Allocator, name: []const u8, args: ?[]const u8) !Value {
    return callOn(f, a, tools.answer, name, args);
}

/// `call` of a list's tool by its `answer`.
pub fn callOn(f: *Fixture, a: Allocator, answer: tools.AnswerFn, name: []const u8, args: ?[]const u8) !Value {
    const ans = try askOn(f, a, answer, name, args, true, 0) orelse return error.Waits;
    if (ans.is_error) return error.ToolFailed;
    return std.json.parseFromSliceLeaky(Value, a, ans.text, .{});
}

pub fn get(v: Value, name: []const u8) !Value {
    return rstd.mcp.Server.field(v, name) orelse error.Missing;
}
