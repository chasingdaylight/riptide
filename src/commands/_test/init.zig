const std = @import("std");

const init = @import("../init.zig");

const testing = std.testing;

/// Runs `riptide init` with `args`, and returns what it said
fn initWith(arena: std.mem.Allocator, args: []const []const u8) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    try testing.expectEqual(0, try init.run(arena, testing.io, args, &out.writer));
    return out.written();
}

test "init writes the standard files and a manifest, and leaves what is there" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const first = try initWith(a, &.{ "--lang", "zig", dir });
    try testing.expect(std.mem.find(u8, first, "riptide_form.zig\n") != null);
    try testing.expect(std.mem.find(u8, first, "app.manifest\n") != null);
    var buf: [64]u8 = undefined;
    const text = try tmp.dir.readFile(testing.io, "app.manifest", &buf);
    try testing.expect(std.mem.startsWith(u8, text, "<?xml"));
    const again = try initWith(a, &.{ "--lang", "zig", dir });
    try testing.expect(std.mem.find(u8, again, "riptide_form.zig: exists, left as it is") != null);
    try testing.expect(std.mem.find(u8, again, "app.manifest: a manifest, so app.manifest is not written") != null);
}

test "init writes no manifest where the project has one of its own" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "program.exe.manifest", .data = "<?xml?>" });
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const said = try initWith(a, &.{ "--lang", "c", dir });
    try testing.expect(std.mem.find(u8, said, "program.exe.manifest: a manifest, so app.manifest is not written") != null);
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "app.manifest", .{}));
}
