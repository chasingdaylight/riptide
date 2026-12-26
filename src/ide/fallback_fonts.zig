//! The fonts that draw what the user's fonts have no glyph for (#565), in
//! the order emanspeaks decided: those the setting `fallback_fonts` names,
//! the installed font packages' it does not, by name, then the two RIPTIDE
//! carries (`build/carried_fonts.zig`): Droid Sans Fallback for Chinese,
//! Japanese and Korean, and Noto Color Emoji. The system's come after them
//! all (`rgl.font.cache.Cache.useSystemFallback`, asked for by the window).

const std = @import("std");
const carried = @import("carried_fonts");
const fnt = @import("rstd").rgl.font.cache;
pub const FontFile = @import("packages.zig").Packages.FontFile;

const Allocator = std.mem.Allocator;

pub const Opened = struct {
    tags: []const fnt.Tag,
    /// The last font named that could not be read, if any.
    failed: ?[]const u8 = null,
};

/// The fallback fonts' tags in `cache`, in `arena`. `named` is the setting:
/// separated by `;`, each an installed package's name, a font file's path,
/// or a font's file name or family among the system's fonts.
pub fn open(arena: Allocator, cache: *fnt.Cache, io: std.Io, named: []const u8, installed: []const FontFile) Allocator.Error!Opened {
    var tags: std.ArrayList(fnt.Tag) = .empty;
    var failed: ?[]const u8 = null;
    var it = std.mem.tokenizeScalar(u8, named, ';');
    while (it.next()) |part| {
        const name = std.mem.trim(u8, part, " ");
        if (name.len == 0) continue;
        const path = for (installed) |f| {
            if (std.mem.eql(u8, f.name, name)) break f.path;
        } else name;
        if (!try add(arena, &tags, cache, io, path)) failed = name;
    }
    for (installed) |f| if (!try add(arena, &tags, cache, io, f.path)) {
        failed = f.name;
    };
    try addCarried(arena, &tags, cache);
    return .{ .tags = tags.items, .failed = failed };
}

fn addCarried(arena: Allocator, tags: *std.ArrayList(fnt.Tag), cache: *fnt.Cache) Allocator.Error!void {
    for ([_][]const u8{ carried.ideographs, carried.emoji }) |data| {
        const tag = cache.tagFromData(data) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // a test opens both
            error.FontInvalid => continue,
        };
        try tags.append(arena, tag);
    }
}

/// Adds the font at `path` unless it is there; whether it could be read.
fn add(arena: Allocator, tags: *std.ArrayList(fnt.Tag), cache: *fnt.Cache, io: std.Io, path: []const u8) Allocator.Error!bool {
    const tag = cache.tagFromPath(io, path) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    if (std.mem.findScalar(fnt.Tag, tags.items, tag) == null) try tags.append(arena, tag);
    return true;
}

test {
    _ = @import("_test/fallback_fonts.zig");
}
