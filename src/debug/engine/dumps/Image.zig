//! The file of a crash dump's module, where it is the one the program had
//! loaded: what the dump leaves out of its code and constants is read from
//! it. The time stamp decides, as in the reference, and also the size and
//! the debug info both name, since a linker may write any time stamp.

const std = @import("std");
const rstd = @import("rstd");
const Mapped = @import("../../Mapped.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const pe = rstd.pe;
const Module = @import("Dump.zig").Module;
const Image = @This();

file: Mapped,
info: pe.BinInfo,

/// The file at `path`, if it is `module`'s image.
pub fn open(gpa: Allocator, io: Io, path: []const u8, module: *const Module) Allocator.Error!?Image {
    var file = Mapped.open(io, path) orelse return null;
    var good = false;
    defer if (!good) file.close(io);
    var info = pe.BinInfo.init(gpa, file.bytes) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotPe, error.TruncatedHeader, error.UnknownOptionalHeader => return null,
    };
    defer if (!good) info.deinit(gpa);
    if (info.timestamp != module.time_date_stamp or info.image_size != module.range.len()) return null;
    if (module.codeview.magic != 0) if (try codeViewOf(gpa, &info, file.bytes)) |cv| {
        if (cv.magic != module.codeview.magic or !cv.guid.eql(module.codeview.guid)) return null;
    };
    good = true;
    return .{ .file = file, .info = info };
}

pub fn close(i: *Image, gpa: Allocator, io: Io) void {
    i.info.deinit(gpa);
    i.file.close(io);
}

/// The bytes the image has in memory at `voff`, loaded at `base`.
pub fn read(i: *const Image, base: u64, voff: u64, dst: []u8) u64 {
    return pe.loaded.read(&i.info, i.file.bytes, base, voff, dst);
}

/// The PDB the image names, its path in the image; null for none.
pub fn codeView(i: *const Image, gpa: Allocator) Allocator.Error!?pe.CodeView {
    return codeViewOf(gpa, &i.info, i.file.bytes);
}

fn codeViewOf(gpa: Allocator, info: *const pe.BinInfo, data: []const u8) Allocator.Error!?pe.CodeView {
    const list = try pe.debugInfos(gpa, data, info.directory(data, .debug) catch return null);
    defer gpa.free(list);
    for (list) |d| if (d.cv_magic != 0) return .{ .magic = d.cv_magic, .path = d.path, .guid = d.guid, .age = d.age };
    return null;
}
