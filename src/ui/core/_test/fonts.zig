//! Test helpers: a cache with a font from the Windows fonts folder, or a
//! skipped test when that font is missing.

const std = @import("std");
const font = @import("rstd").rgl.font.cache;

const testing = std.testing;

pub const consolas = "C:\\Windows\\Fonts\\consola.ttf";
pub const segoe = "C:\\Windows\\Fonts\\segoeui.ttf";

/// `path`'s tag in `cache`, or `error.SkipZigTest` when the file is missing.
pub fn open(cache: *font.Cache, path: []const u8) !font.Tag {
    return cache.tagFromPath(testing.io, path) catch |err| switch (err) {
        error.FontNotFound => return error.SkipZigTest,
        else => return err,
    };
}
