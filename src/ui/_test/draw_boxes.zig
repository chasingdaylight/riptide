//! Test helpers: the box tree drawn by `paint.drawUi`, the real routine,
//! and a surface written to a PNG to look at.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");
const paint = @import("../paint/__root__.zig");

const rgl = rstd.rgl;
const draw = rgl.drawlist;
const font = rgl.font.cache;
const Allocator = std.mem.Allocator;
const Box = core.Box;
const State = core.State;

/// The last build of `ui` into `bucket`, as the window draws it; `cache`
/// and `root` must be the state's own.
pub fn drawBoxes(arena: Allocator, ui: *State, cache: *font.Cache, root: *Box, bucket: *draw.Bucket) !void {
    std.debug.assert(ui.font_cache == cache and ui.rootBox() == root);
    try paint.drawUi(ui, arena, bucket, .{});
}

/// The software surface as a PNG at `path`, under the working directory.
pub fn writePng(arena: Allocator, surface: *const rgl.Surface, path: []const u8) !void {
    const png = try rgl.codecs.png.encode(arena, &surface.impl.sw.target);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(std.testing.io, ".zig-cache/tmp");
    try dir.writeFile(std.testing.io, .{ .sub_path = path, .data = png });
}
