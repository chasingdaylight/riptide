const std = @import("std");
const embedded = @import("../embedded.zig");
const harness = @import("harness.zig");

const testing = std.testing;

fn hasDwarf(path: []const u8) !bool {
    return embedded.hasDwarf(testing.allocator, testing.io, path);
}

test "engine: which images carry DWARF" {
    try testing.expect(try hasDwarf(harness.dwarf4_program.exe));
    try testing.expect(try hasDwarf(harness.zig_dwarf_program.exe));
    try testing.expect(!try hasDwarf(harness.c_program.exe));
    // a file of another kind, none, and no path
    try testing.expect(!try hasDwarf(harness.c_program.src));
    try testing.expect(!try hasDwarf("no such file"));
    try testing.expect(!try hasDwarf(""));
}
