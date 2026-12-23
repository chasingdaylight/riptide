//! The icon fonts the interface draws with (`src/ui/icons`), from the
//! package chasingdaylight/fonts (`build.zig.zon`), as the module
//! `icon_fonts`: one constant of each font's bytes, named after its set.

const std = @import("std");

/// Each font's set and its path in the package.
const files = [_]struct { set: []const u8, path: []const u8 }{
    .{ .set = "codicons", .path = "codicons/dist/codicon.ttf" },
    .{ .set = "font_awesome_4", .path = "font-awesome-4/fonts/fontawesome-webfont.ttf" },
    .{ .set = "elusive_icons", .path = "elusive-icons/fonts/elusiveicons-webfont.ttf" },
    .{ .set = "phosphor", .path = "phosphor/src/regular/Phosphor.ttf" },
    .{ .set = "material_design_icons_7", .path = "material-design-icons-7/fonts/materialdesignicons-webfont.ttf" },
};

pub fn module(b: *std.Build) *std.Build.Module {
    const dep = b.dependency("fonts", .{});
    const wf = b.addWriteFiles();
    var source: []const u8 = "";
    for (files) |f| {
        _ = wf.addCopyFile(dep.path(f.path), b.fmt("{s}.ttf", .{f.set}));
        source = b.fmt("{s}pub const {s} = @embedFile(\"{s}.ttf\");\n", .{ source, f.set, f.set });
    }
    return b.createModule(.{ .root_source_file = wf.add("icon_fonts.zig", source) });
}
