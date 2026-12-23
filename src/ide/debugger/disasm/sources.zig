//! The source lines a disassembly shows before its instructions, read from
//! the files on the disk, as the reference reads them through its file
//! cache; each file is read once for each disassembly made.

const std = @import("std");
const debug = @import("../../../debug/__root__.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const text = debug.disasm.text;

/// The most of a source file read.
const max_file = 1 << 24;

pub const Files = struct {
    io: ?Io,
    /// Where the files' bytes are kept: the frame's arena.
    arena: Allocator,
    read: std.StringHashMapUnmanaged(?[]const u8) = .empty,

    pub fn sources(self: *Files) text.Sources {
        return .{ .ctx = self, .line = &line };
    }

    /// The bytes of the file at `path`; null where it cannot be read.
    fn contents(self: *Files, path: []const u8) Allocator.Error!?[]const u8 {
        const gop = try self.read.getOrPut(self.arena, path);
        if (gop.found_existing) return gop.value_ptr.*;
        gop.key_ptr.* = try self.arena.dupe(u8, path);
        gop.value_ptr.* = null;
        const io = self.io orelse return null;
        gop.value_ptr.* = Io.Dir.cwd().readFileAlloc(io, path, self.arena, .limited(max_file)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        return gop.value_ptr.*;
    }
};

/// Line `num` (from 1) of the file at `path`.
fn line(ctx: ?*anyopaque, a: Allocator, path: []const u8, num: u32) Allocator.Error!text.SourceLine {
    _ = a;
    const p = ctx orelse return .missing;
    const self: *Files = @ptrCast(@alignCast(p));
    const data = try self.contents(path) orelse return .missing;
    var it = std.mem.splitScalar(u8, data, '\n');
    var i: u32 = 1;
    while (it.next()) |l| : (i += 1) {
        if (i == num) return .{ .text = l };
    }
    return .missing;
}
