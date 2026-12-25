const std = @import("std");
const embedded = @import("../embedded.zig");
const build_options = @import("build_options");
const image_arch = @import("../../info/image_arch.zig");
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

test "engine: which processor an image is for" {
    const of = image_arch.ofFile;
    try testing.expectEqual(.x64, try of(testing.allocator, testing.io, harness.c_program.exe));
    try testing.expectEqual(.x86, try of(testing.allocator, testing.io, build_options.debuggee_x86_exe));
    // no image, no file and no path
    try testing.expectEqual(null, try of(testing.allocator, testing.io, harness.c_program.src));
    try testing.expectEqual(null, try of(testing.allocator, testing.io, "no such file"));
    try testing.expectEqual(null, try of(testing.allocator, testing.io, ""));
}
