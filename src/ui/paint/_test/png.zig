//! Test helper: a software surface written to a PNG to look at.

const std = @import("std");
const rgl = @import("rstd").rgl;

/// `surface` as a PNG at `path`, under the working directory's `.zig-cache/tmp`.
pub fn write(arena: std.mem.Allocator, surface: *const rgl.Surface, path: []const u8) !void {
    const png = try rgl.codecs.png.encode(arena, &surface.impl.sw.target);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(std.testing.io, ".zig-cache/tmp");
    try dir.writeFile(std.testing.io, .{ .sub_path = path, .data = png });
}
