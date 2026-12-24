//! The `.dwo` files an image names where its DWARF is split (#626), as
//! GCC's and Clang's `-gsplit-dwarf` write them: found at the path the
//! image has, or beside the image, where it was moved with them.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const SplitFile = rstd.rdi.fromdwarf.SplitFile;

/// The bytes of `file`, named by the image at `image_path`; null where
/// there is none of this image. Only one changed after `newer_than` is
/// looked at, where that is given.
pub fn read(arena: Allocator, io: Io, image_path: []const u8, file: SplitFile, newer_than: ?Io.Timestamp) Allocator.Error!?[]const u8 {
    const folder = Io.Dir.path.dirname(image_path) orelse ".";
    const beside = try Io.Dir.path.join(arena, &.{ folder, baseName(file.path) });
    for ([_][]const u8{ file.path, beside }) |path| {
        if (newer_than) |t| {
            const st = Io.Dir.cwd().statFile(io, path, .{}) catch continue;
            if (st.mtime.toNanoseconds() <= t.toNanoseconds()) continue;
        }
        const data = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        if (try file.matches(arena, data)) return data;
    }
    return null;
}

/// Whether one of the files the image at `image_path` names was written
/// after `time` and is of it.
pub fn changedAfter(arena: Allocator, io: Io, image_path: []const u8, time: Io.Timestamp) Allocator.Error!bool {
    const file = Io.Dir.cwd().openFile(io, image_path, .{}) catch return false;
    defer file.close(io);
    const size = std.math.cast(usize, file.length(io) catch return false) orelse return false;
    if (size == 0) return false;
    var map = file.createMemoryMap(io, .{ .len = size, .protection = .{ .read = true, .write = false }, .populate = false }) catch return false;
    defer map.destroy(io);
    for (try rstd.rdi.fromdwarf.splitFiles(arena, map.memory[0..size])) |f| {
        if (try read(arena, io, image_path, f, time) != null) return true;
    }
    return false;
}

/// The name past the last slash of either kind.
fn baseName(path: []const u8) []const u8 {
    const i = std.mem.findLastAny(u8, path, "/\\") orelse return path;
    return path[i + 1 ..];
}
