//! The file with an image's DWARF that its section `.gnu_debuglink` names
//! (#865), found where gdb and lldb look beside the image: in its folder
//! and in the folder `.debug` there. It counts only with the CRC-32 the
//! image has of it.

const std = @import("std");
const rstd = @import("rstd");
const Mapped = @import("../Mapped.zig");
const split_dwarf = @import("split_dwarf.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const debug_link = rstd.dwarf.debug_link;

/// What an image's debug file is.
pub const Found = struct {
    path: []const u8,
    mapped: Mapped,
};

/// The debug file of `image`, the bytes of the one at `image_path`, for the
/// caller to close; null where it names none, or none of this image is
/// there. The path is `gpa`'s.
pub fn find(gpa: Allocator, io: Io, image_path: []const u8, image: []const u8) Allocator.Error!?Found {
    const link = try debug_link.ofImage(gpa, image) orelse return null;
    const folder = Io.Dir.path.dirname(image_path) orelse ".";
    for ([_][]const u8{ "", ".debug" }) |sub| {
        const path = try Io.Dir.path.join(gpa, &.{ folder, sub, link.name });
        var m = Mapped.open(io, path) orelse {
            gpa.free(path);
            continue;
        };
        // an image may be named as its own
        if (try rstd.rdi.fromdwarf.hasDwarf(gpa, m.bytes) and link.matches(m.bytes)) return .{ .path = path, .mapped = m };
        m.close(io);
        gpa.free(path);
    }
    return null;
}

/// Whether the debug file of the image at `image_path`, or a `.dwo` file it
/// names, was written after `time`.
pub fn changedAfter(arena: Allocator, io: Io, image_path: []const u8, time: Io.Timestamp) Allocator.Error!bool {
    var image = Mapped.open(io, image_path) orelse return false;
    defer image.close(io);
    if (try rstd.rdi.fromdwarf.hasDwarf(arena, image.bytes)) return false;
    var found = try find(arena, io, image_path, image.bytes) orelse return false;
    defer found.mapped.close(io);
    const st = found.mapped.file.stat(io) catch return false;
    return st.mtime.toNanoseconds() > time.toNanoseconds() or try split_dwarf.changedAfter(arena, io, found.path, time);
}
