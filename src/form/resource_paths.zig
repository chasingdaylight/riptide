//! The paths by which a form names its icon, relative to the form's file,
//! and the names RIPTIDE makes of them for the project's resource script
//! (emanspeaks, 2026-12-22; #196). The standard files make the same name of
//! a path to load the resource.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// What the name of a resource begins with
pub const prefix = "RIPTIDE_";

/// The longest path, in characters, that names a resource
pub const max_path = 200;

pub const Kind = enum { icon, bitmap };

/// The kind of resource a file is by its extension, in any case: `.ico` an
/// icon, `.bmp` a bitmap; null for neither
pub fn kindOf(path: []const u8) ?Kind {
    if (std.ascii.endsWithIgnoreCase(path, ".ico")) return .icon;
    if (std.ascii.endsWithIgnoreCase(path, ".bmp")) return .bitmap;
    return null;
}

/// Whether `path` can name a resource of `kind`: a file of that kind, by a
/// path relative to the form's file, in UTF-8, with no quote, colon or
/// control character, of `max_path` characters at most
pub fn isPath(path: []const u8, kind: Kind) bool {
    if (kindOf(path) != kind or !std.unicode.utf8ValidateSlice(path)) return false;
    if (path[0] == '/' or path[0] == '\\') return false;
    for (path) |c| if (c == '"' or c == ':' or c < 0x20) return false;
    const n = std.unicode.utf8CountCodepoints(path) catch return false;
    return n <= max_path;
}

/// The name of the resource of the file a form names by `path`: `RIPTIDE_`,
/// then each character of the path, an ASCII letter in capitals, a digit as
/// it is, any other an underscore. `path` is valid UTF-8.
pub fn name(arena: Allocator, path: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, prefix);
    var it = std.unicode.Utf8View.initUnchecked(path).iterator();
    while (it.nextCodepoint()) |c| {
        const ch: u8 = if (c < 0x80 and std.ascii.isAlphanumeric(@intCast(c))) std.ascii.toUpper(@intCast(c)) else '_';
        try out.append(arena, ch);
    }
    return out.items;
}

/// Whether `path` can name an image: an icon or a bitmap (`isPath`)
pub fn isImage(path: []const u8) bool {
    const kind = kindOf(path) orelse return false;
    return isPath(path, kind);
}
