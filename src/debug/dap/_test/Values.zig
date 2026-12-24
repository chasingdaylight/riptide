//! Tests: the address an adapter's value names.

const std = @import("std");
const Values = @import("../Values.zig");

const testing = std.testing;

test "dap values: a pointer's address is its value, another's where it is" {
    const pointer: Values.Entry = .{ .name = "p", .value = "0x000000f4 \"text\"", .memory = "0x10" };
    try testing.expectEqual(@as(?u64, 0xf4), pointer.address());
    const number: Values.Entry = .{ .name = "n", .value = "34", .memory = "0x10" };
    try testing.expectEqual(@as(?u64, 0x10), number.address());
    try testing.expectEqual(@as(?u64, 34), number.number());
    const array: Values.Entry = .{ .name = "a", .value = "int[4] @ 0x20" };
    try testing.expectEqual(null, array.address());
    try testing.expectEqual(null, array.number());
}
