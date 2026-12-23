//! RIPTIDE's local folder, `%LOCALAPPDATA%\riptide`: the machine's, not the
//! roaming user's, where the index, the packages and the downloads go.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// The folder, none without `LOCALAPPDATA`.
pub fn folder(arena: Allocator, environ: *const std.process.Environ.Map) Allocator.Error!?[]const u8 {
    const local = environ.get("LOCALAPPDATA") orelse return null;
    return try std.Io.Dir.path.join(arena, &.{ local, "riptide" });
}
