//! The fonts that draw what the user's fonts lack (`src/ide/fallback_fonts.zig`),
//! from the package chasingdaylight/fonts (`build.zig.zon`), as the module
//! `fallback_fonts`: Droid Sans Fallback's bytes (`text`), Noto Color
//! Emoji's (`emoji`), and their licenses, which a test holds equal to the
//! ones in `licenses/`.

const std = @import("std");

/// The module's names, the package's files and the licenses kept here.
const files = [_]struct { []const u8, []const u8 }{
    .{ "text", "droid-sans-fallback/data/fonts/DroidSansFallback.ttf" },
    .{ "text_license", "droid-sans-fallback/data/fonts/NOTICE" },
    .{ "emoji", "noto-color-emoji/2D/fonts/Noto-COLRv1.ttf" },
    .{ "emoji_license", "noto-color-emoji/2D/fonts/LICENSE" },
};

const kept = [_]struct { []const u8, []const u8 }{
    .{ "kept_text_license", "licenses/droid-sans-fallback.txt" },
    .{ "kept_emoji_license", "licenses/noto-color-emoji.txt" },
};

pub fn module(b: *std.Build) *std.Build.Module {
    const fonts = b.dependency("fonts", .{});
    const wf = b.addWriteFiles();
    var source: []const u8 = "";
    for (files) |f| {
        _ = wf.addCopyFile(fonts.path(f[1]), f[0]);
        source = b.fmt("{s}pub const {s} = @embedFile(\"{s}\");\n", .{ source, f[0], f[0] });
    }
    for (kept) |f| {
        _ = wf.addCopyFile(b.path(f[1]), f[0]);
        source = b.fmt("{s}pub const {s} = @embedFile(\"{s}\");\n", .{ source, f[0], f[0] });
    }
    return b.createModule(.{ .root_source_file = wf.add("fallback_fonts.zig", source) });
}
