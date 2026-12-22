//! The path helpers the engine needs: normal forms, a path relative to a
//! folder, and a file's time stamp. Ported from the RAD Debugger's
//! `base/base_strings.c` (`path_normalized_from_string`,
//! `path_relative_dst_from_absolute_dst_src`) at d33d0a49 (MIT; Epic Games
//! Tools).

const std = @import("std");
const info = @import("../info/__root__.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const path = Io.Dir.path;

/// `path_normalized_from_string`: dots resolved, forward slashes.
pub fn normalized(arena: Allocator, p: []const u8) Allocator.Error![]const u8 {
    if (p.len == 0) return "";
    const r = try path.resolveAlloc(arena, &.{p});
    for (r) |*c| {
        if (c.* == '\\') c.* = '/';
    }
    return r;
}

/// Lower case with forward slashes, as an RDI's normal source paths are.
pub fn lowerSlashes(arena: Allocator, p: []const u8) Allocator.Error![]const u8 {
    const r = try arena.alloc(u8, p.len);
    for (r, p) |*d, c| d.* = if (c == '\\') '/' else std.ascii.toLower(c);
    return r;
}

fn chopLastSlash(p: []const u8) []const u8 {
    const i = std.mem.findLastAny(u8, p, "/\\") orelse return "";
    return p[0..i];
}

fn skipLastSlash(p: []const u8) []const u8 {
    const i = std.mem.findLastAny(u8, p, "/\\") orelse return p;
    return p[i + 1 ..];
}

fn splitPath(arena: Allocator, p: []const u8) Allocator.Error![]const []const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, p, "/\\");
    while (it.next()) |s| try parts.append(arena, s);
    return parts.items;
}

/// `path_relative_dst_from_absolute_dst_src`: `dst` from the folder `src`,
/// or `dst` itself where the two share nothing.
pub fn relativeFrom(arena: Allocator, dst: []const u8, src: []const u8) Allocator.Error![]const u8 {
    const dst_name = skipLastSlash(dst);
    const src_folders = try splitPath(arena, src);
    const dst_folders = try splitPath(arena, chopLastSlash(dst));
    var backtracks = src_folders.len;
    for (src_folders, 0..) |s, i| {
        if (i >= dst_folders.len or !std.ascii.eqlIgnoreCase(s, dst_folders[i])) break;
        backtracks -= 1;
    }
    if (backtracks >= src_folders.len) return dst;
    var parts: std.ArrayList([]const u8) = .empty;
    for (0..backtracks) |_| try parts.append(arena, "..");
    var unique = false;
    for (dst_folders, 0..) |d, i| {
        if (!unique and (i >= src_folders.len or !std.ascii.eqlIgnoreCase(src_folders[i], d))) unique = true;
        if (unique) try parts.append(arena, d);
    }
    try parts.append(arena, dst_name);
    return std.mem.join(arena, "/", parts.items);
}

/// The folder of `p`, without its last slash; `str8_chop_last_slash`.
pub const folder = chopLastSlash;

/// The file name of `p`; `str8_skip_last_slash`.
pub const fileName = skipLastSlash;

/// `p` without its last extension; `str8_chop_last_dot`.
pub fn chopLastDot(p: []const u8) []const u8 {
    const i = std.mem.findScalarLast(u8, p, '.') orelse return p;
    return p[0..i];
}

/// A file's size and time stamp, zeros where it cannot be read;
/// `properties_from_file_path`.
pub const Props = struct { size: u64 = 0, modified: u64 = 0 };

pub fn props(io: Io, p: []const u8) Props {
    if (p.len == 0) return .{};
    const st = Io.Dir.cwd().statFile(io, p, .{}) catch return .{};
    return .{ .size = st.size, .modified = info.timestampOf(st.mtime) };
}
