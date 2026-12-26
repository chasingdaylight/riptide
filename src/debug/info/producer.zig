//! The name RIPTIDE's converter leaves in an RDI file, with the converter's
//! own version: one of an older version is converted again, as the format's
//! encoding version says nothing of a converter's faults mended (#622,
//! #632). The RAD Debugger's files are taken as they are.

const std = @import("std");

const own = "RIPTIDE";
/// Raised where the converter writes something new or mends a fault.
/// 1: a lone location keeps its range (rstd N425); the table of calls.
/// 2: `.dwo` files.
/// 3: a local at an address at a register's offset (rstd N441).
/// 4: PDBs of 32-bit programs (rstd N473).
/// 5: the frames of 32-bit functions, and the locals placed from them (#847).
/// 6: variables in parts, what is not known of them marked (#860).
/// 7: the frames of x64 ELF images (rstd N491).
const version = "7";

pub const name = own ++ " " ++ version;

/// Whether `producer` is an older converter of RIPTIDE's.
pub fn isOutdated(producer: []const u8) bool {
    return std.mem.startsWith(u8, producer, own) and !std.mem.eql(u8, producer, name);
}
