const std = @import("std");

const codegen = @import("../__root__.zig");
const loading = @import("../../form/load.zig");

const examples_dir = @import("build_options").examples_dir;

// The generated files kept beside each example's form are what its form
// generates now. When a generator changes, write them again:
// riptide gen --lang c FORM, riptide gen --lang zig FORM.
test "the examples' generated code is current" {
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var dir = try std.Io.Dir.cwd().openDir(io, examples_dir, .{});
    defer dir.close(io);
    var problems: std.Io.Writer.Allocating = .init(arena);
    const path = "hello/hello.rform";
    const form = loading.load(arena, std.testing.allocator, io, dir, path, &problems.writer) catch |err| {
        std.debug.print("{s}", .{problems.written()});
        return err;
    };
    for ([_]codegen.Language{ .c, .zig }) |language| {
        for (try codegen.generate(arena, &form, path, language)) |file| {
            const kept_path = try std.Io.Dir.path.join(arena, &.{ "hello", file.name });
            const kept = try dir.readFileAlloc(io, kept_path, arena, .limited(1 << 24));
            try std.testing.expectEqualStrings(kept, file.text);
        }
    }
}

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
