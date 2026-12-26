//! A file mapped for reading: a crash dump or the image of a module, while
//! the dump is open, or a file with debug information.

const std = @import("std");

const Io = std.Io;
const Mapped = @This();

file: Io.File,
map: Io.File.MemoryMap,
bytes: []const u8,

/// Null where the file cannot be opened or is empty.
pub fn open(io: Io, path: []const u8) ?Mapped {
    if (path.len == 0) return null;
    const file = Io.Dir.cwd().openFile(io, path, .{}) catch return null;
    const size = std.math.cast(usize, file.length(io) catch 0) orelse 0;
    if (size != 0) if (file.createMemoryMap(io, .{ .len = size, .protection = .{ .read = true, .write = false }, .populate = false })) |map| {
        return .{ .file = file, .map = map, .bytes = map.memory[0..size] };
    } else |_| {};
    file.close(io);
    return null;
}

pub fn close(m: *Mapped, io: Io) void {
    m.map.destroy(io);
    m.file.close(io);
}
