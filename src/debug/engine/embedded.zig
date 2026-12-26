//! Whether an image has DWARF, as MinGW's GCC writes it, or Clang and
//! `zig cc` asked for it: in itself, or in the file it names.

const std = @import("std");
const rstd = @import("rstd");
const debug_link = @import("../info/debug_link.zig");
const Mapped = @import("../Mapped.zig");

const Io = std.Io;
const Allocator = std.mem.Allocator;

/// Whether the image at `path` has DWARF. It is mapped, not read, so that
/// one without costs its headers only.
pub fn hasDwarf(gpa: Allocator, io: Io, path: []const u8) Allocator.Error!bool {
    var image = Mapped.open(io, path) orelse return false;
    defer image.close(io);
    return rstd.rdi.fromdwarf.hasDwarf(gpa, image.bytes);
}

/// Whether the image at `path` names a file with its DWARF that is there
/// (#865).
pub fn namesDwarf(gpa: Allocator, io: Io, path: []const u8) Allocator.Error!bool {
    var image = Mapped.open(io, path) orelse return false;
    defer image.close(io);
    var found = try debug_link.find(gpa, io, path, image.bytes) orelse return false;
    found.mapped.close(io);
    gpa.free(found.path);
    return true;
}
