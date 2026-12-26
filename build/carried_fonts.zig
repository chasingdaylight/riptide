//! The fonts RIPTIDE carries, from the package chasingdaylight/fonts
//! (`build.zig.zon`), as the module `carried_fonts`: the interface's and
//! the code's (`src/ide/font_settings.zig`), the interface's other faces,
//! and those that draw what these lack (`src/ide/fallback_fonts.zig`);
//! each one's bytes under its name, and the licenses, which a test holds
//! equal to the ones in `licenses/`.

// cspell:ignore Arimo

const std = @import("std");

/// A font by its name in the module: its file, its license and the copy
/// kept here.
const Font = struct { name: []const u8, file: []const u8, license: []const u8, kept: []const u8 };

/// The code's and the terminal's font.
const code: Font = .{ .name = "code", .file = "nerd-fonts/JetBrainsMono/JetBrainsMonoNerdFontMono-Regular.ttf", .license = "nerd-fonts/JetBrainsMono/OFL.txt", .kept = "licenses/jetbrains-mono.txt" };

const fonts = [_]Font{
    .{ .name = "main", .file = "nerd-fonts/Arimo/ArimoNerdFont-Regular.ttf", .license = "nerd-fonts/Arimo/OFL.txt", .kept = "licenses/arimo.txt" },
    // the package has the regular Nerd Font alone; the letters are the same
    .{ .name = "main_strong", .file = "arimo/fonts/ttf/Arimo-Bold.ttf", .license = "arimo/OFL.txt", .kept = "licenses/arimo.txt" },
    .{ .name = "main_emphasis", .file = "arimo/fonts/ttf/Arimo-Italic.ttf", .license = "arimo/OFL.txt", .kept = "licenses/arimo.txt" },
    .{ .name = "main_strong_emphasis", .file = "arimo/fonts/ttf/Arimo-BoldItalic.ttf", .license = "arimo/OFL.txt", .kept = "licenses/arimo.txt" },
    code,
    .{ .name = "ideographs", .file = "droid-sans-fallback/data/fonts/DroidSansFallback.ttf", .license = "droid-sans-fallback/data/fonts/NOTICE", .kept = "licenses/droid-sans-fallback.txt" },
    .{ .name = "emoji", .file = "noto-color-emoji/2D/fonts/Noto-COLRv1.ttf", .license = "noto-color-emoji/2D/fonts/LICENSE", .kept = "licenses/noto-color-emoji.txt" },
};

pub fn module(b: *std.Build) *std.Build.Module {
    const package = b.dependency("fonts", .{});
    const wf = b.addWriteFiles();
    var source: []const u8 = "";
    var licenses: []const u8 = "";
    for (fonts) |f| {
        _ = wf.addCopyFile(package.path(f.file), f.name);
        _ = wf.addCopyFile(package.path(f.license), b.fmt("{s}_license", .{f.name}));
        _ = wf.addCopyFile(b.path(f.kept), b.fmt("{s}_kept", .{f.name}));
        source = b.fmt("{s}pub const {s} = @embedFile(\"{s}\");\n", .{ source, f.name, f.name });
        licenses = b.fmt("{s}    .{{ @embedFile(\"{s}_license\"), @embedFile(\"{s}_kept\") }},\n", .{ licenses, f.name, f.name });
    }
    source = b.fmt("{s}/// Each font's license in the package, and the one kept.\npub const licenses = [_][2][]const u8{{\n{s}}};\n", .{ source, licenses });
    return b.createModule(.{ .root_source_file = wf.add("carried_fonts.zig", source) });
}
