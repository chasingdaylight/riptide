//! The texts of files that no tab has open, each read from the disk once
//! for one answer's places (#661).

const std = @import("std");
const rstd = @import("rstd");
const language_servers = @import("../language_servers.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Buffer = rstd.text.Buffer;

const DiskTexts = @This();

/// The most read for one answer, as the window waits for it.
pub const max_total = 64 << 20;

gpa: Allocator,
io: ?Io,
/// By path, which the caller keeps; null for a file that was not read.
files: std.StringHashMapUnmanaged(?Buffer) = .empty,
left: usize = max_total,

pub fn deinit(self: *DiskTexts) void {
    var it = self.files.valueIterator();
    while (it.next()) |f| if (f.*) |*b| b.deinit();
    self.files.deinit(self.gpa);
}

/// The text of `path`, or null where it cannot be read or is too much;
/// valid until the next call.
pub fn get(self: *DiskTexts, path: []const u8) Allocator.Error!?*const Buffer {
    const io = self.io orelse return null;
    const e = try self.files.getOrPut(self.gpa, path);
    if (!e.found_existing) {
        e.value_ptr.* = null;
        e.value_ptr.* = try self.read(io, path);
    }
    return if (e.value_ptr.*) |*b| b else null;
}

fn read(self: *DiskTexts, io: Io, path: []const u8) Allocator.Error!?Buffer {
    const limit = @min(self.left, language_servers.max_bytes);
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, self.gpa, .limited(limit)) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
    self.left -= bytes.len;
    return Buffer.initFile(self.gpa, bytes) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidUtf16 => null,
    };
}
