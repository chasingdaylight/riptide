//! The icon font the interface draws with (`src/ui/icons`), made by
//! rstd's `buildutils.addIconFont` from the list `src/ui/icons/icons.zon`
//! and the package chasingdaylight/fonts (`build.zig.zon`), as the module
//! `icon_font`: the font's bytes (`font`), its license list (`license`)
//! and the one kept in `licenses/icons.txt` (`committed_license`), which a
//! test holds equal and `zig build icons-license` rewrites.

const std = @import("std");
const rstdbuild = @import("rstd").buildutils;

const license_path = "licenses/icons.txt";

pub fn module(b: *std.Build) !*std.Build.Module {
    const fonts = b.dependency("fonts", .{});
    const made = try rstdbuild.addIconFont(b, .{ .list = b.path("src/ui/icons/icons.zon"), .sources = fonts.path("") });
    const license = made.license(b, "riptide-icons");
    const update = b.addUpdateSourceFiles();
    update.addCopyFileToSource(license, license_path);
    b.step("icons-license", "Write " ++ license_path ++ " from the icon list").dependOn(&update.step);

    const wf = b.addWriteFiles();
    _ = wf.addCopyFile(made.font(b, "riptide-icons"), "riptide-icons.ttf");
    _ = wf.addCopyFile(license, "riptide-icons.license.txt");
    _ = wf.addCopyFile(b.path(license_path), "committed.license.txt");
    const source =
        \\pub const font = @embedFile("riptide-icons.ttf");
        \\pub const license = @embedFile("riptide-icons.license.txt");
        \\pub const committed_license = @embedFile("committed.license.txt");
        \\
    ;
    return b.createModule(.{ .root_source_file = wf.add("icon_font.zig", source) });
}
