const std = @import("std");

const codegen = @import("../__root__.zig");

test "a form without controls or events" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const files = try codegen.generate(arena, &.{ .name = "Empty", .quit_on_close = false }, "dir/empty.rform", .c);
    try std.testing.expectEqualStrings("empty.gen.h", files[0].name);
    try std.testing.expectEqualStrings("empty.gen.c", files[1].name);
    try std.testing.expect(std.mem.find(u8, files[1].text, "WM_COMMAND") == null);
    try std.testing.expect(std.mem.find(u8, files[1].text, "PostQuitMessage") == null);
    try std.testing.expect(std.mem.find(u8, files[1].text, "#include \"empty.gen.h\"") != null);
}
