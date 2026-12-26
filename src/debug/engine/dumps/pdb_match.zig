//! Whether a PDB is the one an image was linked with. A program is often
//! built again after its crash dump was written, and its new PDB would name
//! the wrong lines of the old code.

const std = @import("std");
const rstd = @import("rstd");
const Mapped = @import("../../Mapped.zig");

const Allocator = std.mem.Allocator;
const pdb = rstd.pdb;

/// Whether the file at `path` is a PDB with the GUID `guid`.
pub fn hasGuid(gpa: Allocator, io: std.Io, path: []const u8, guid: [16]u8) Allocator.Error!bool {
    var file = Mapped.open(io, path) orelse return false;
    defer file.close(io);
    var table = pdb.msf.RawStreamTable.init(gpa, file.bytes) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    defer table.deinit(gpa);
    const sn = pdb.FixedStream.info;
    const raw = table.streamData(gpa, file.bytes, sn, .{ .min = 0, .max = table.streamSize(sn) }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    defer gpa.free(raw);
    return std.mem.eql(u8, std.mem.asBytes(&pdb.info.infoParse(raw).guid), &guid);
}
