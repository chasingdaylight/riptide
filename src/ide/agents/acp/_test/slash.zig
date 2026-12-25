//! Tests: which slash commands a prompt may mean, and its text completed.

const std = @import("std");
const rstd = @import("rstd");
const slash = @import("../slash.zig");

const testing = std.testing;

test "ide agents acp slash: the commands a prompt may mean" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const all = [_]rstd.acp.updates.Command{
        .{ .name = "plan", .description = "Makes a plan" },
        .{ .name = "web", .description = "Searches", .hint = "what to look for" },
        .{ .name = "planet", .description = "" },
    };
    try testing.expectEqualSlices(usize, &.{}, try slash.matches(a, &all, "plan"));
    try testing.expectEqualSlices(usize, &.{ 0, 1, 2 }, try slash.matches(a, &all, "/"));
    try testing.expectEqualSlices(usize, &.{ 0, 2 }, try slash.matches(a, &all, "/PL"));
    // a whole name with its input is that one command
    try testing.expectEqualSlices(usize, &.{0}, try slash.matches(a, &all, "/plan "));
    try testing.expectEqualSlices(usize, &.{1}, try slash.matches(a, &all, "/web zig news"));
    try testing.expectEqualSlices(usize, &.{}, try slash.matches(a, &all, "/pla x"));
    try testing.expectEqualStrings("/web [what to look for]", try slash.label(a, all[1]));
    try testing.expectEqualStrings("/web ", try slash.completed(a, all[1]));
    try testing.expectEqualStrings("/plan", try slash.completed(a, all[0]));
}
