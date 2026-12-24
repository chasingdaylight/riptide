//! Whether an image carries its debug information itself: DWARF, as
//! MinGW's GCC writes it, or Clang and `zig cc` asked for it.

const std = @import("std");
const rstd = @import("rstd");

const Io = std.Io;
const Allocator = std.mem.Allocator;

/// Whether the image at `path` has DWARF. It is mapped, not read, so that
/// one without costs its headers only.
pub fn hasDwarf(gpa: Allocator, io: Io, path: []const u8) Allocator.Error!bool {
    if (path.len == 0) return false;
    const file = Io.Dir.cwd().openFile(io, path, .{}) catch return false;
    defer file.close(io);
    const size = std.math.cast(usize, file.length(io) catch return false) orelse return false;
    if (size == 0) return false;
    var map = file.createMemoryMap(io, .{ .len = size, .protection = .{ .read = true, .write = false }, .populate = false }) catch return false;
    defer map.destroy(io);
    return rstd.rdi.fromdwarf.hasDwarf(gpa, map.memory[0..size]);
}
