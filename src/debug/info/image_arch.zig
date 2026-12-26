//! Which processor a program's code is for, as its image says.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Arch = rstd.arch.Arch;

/// Of the image at `path`; null where that is no image that can be read, or
/// of a processor not known.
pub fn ofFile(gpa: Allocator, io: Io, path: []const u8) Allocator.Error!?Arch {
    if (path.len == 0) return null;
    const file = Io.Dir.cwd().openFile(io, path, .{}) catch return null;
    defer file.close(io);
    var headers: [4096]u8 = undefined;
    const got = file.readPositionalAll(io, &headers, 0) catch return null;
    var info = rstd.pe.BinInfo.init(gpa, headers[0..got]) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.NotPe, error.TruncatedHeader, error.UnknownOptionalHeader => null,
    };
    defer info.deinit(gpa);
    const arch = Arch.fromCoffMachine(info.machine);
    return if (arch == .null) null else arch;
}
