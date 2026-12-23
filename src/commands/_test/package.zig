const std = @import("std");

const package = @import("../package.zig");

const testing = std.testing;

test "package check reads a folder and a file, and says what is wrong" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.createDirPath(testing.io, "zls");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "zls/0.17.1.riptide_package", .data = @embedFile("../../packages/_test/manifests/zls.riptide_package") });
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});

    var out: std.Io.Writer.Allocating = .init(a);
    try testing.expectEqual(0, try package.run(a, testing.io, &.{ "check", dir }, &out.writer));
    try testing.expect(std.mem.find(u8, out.written(), "/zls/0.17.1.riptide_package: zls 0.17.1, language server\n") != null);
    try testing.expect(std.mem.endsWith(u8, out.written(), "1 manifests read, 0 not\n"));

    try tmp.dir.writeFile(testing.io, .{ .sub_path = "zls/0.17.2.riptide_package", .data = "package: { name: zls }" });
    var again: std.Io.Writer.Allocating = .init(a);
    const file = try a.print("{s}/zls/0.17.2.riptide_package", .{dir});
    try testing.expectEqual(1, try package.run(a, testing.io, &.{ "check", file }, &again.writer));
    try testing.expect(std.mem.find(u8, again.written(), "0.17.2.riptide_package:1: package has no version\n") != null);

    var usage: std.Io.Writer.Allocating = .init(a);
    try testing.expectEqual(2, try package.run(a, testing.io, &.{"list"}, &usage.writer));
}
