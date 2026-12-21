//! The standard files: the code every form of a project uses, written into
//! the project once (`riptide init`). They are kept in `standard/` as real
//! source files, which `zig build examples` compiles as the examples' own.

const syntax = @import("syntax.zig");

/// A file to write into a project
pub const File = struct { name: []const u8, text: []const u8 };

const zig_files = [_]File{
    .{ .name = "riptide_form.zig", .text = @embedFile("standard/riptide_form.zig") },
};

const c_files = [_]File{
    .{ .name = "riptide_form.h", .text = @embedFile("standard/riptide_form.h") },
    .{ .name = "riptide_form.c", .text = @embedFile("standard/riptide_form.c") },
};

/// The standard files of `language`
pub fn files(language: syntax.Language) []const File {
    return switch (language) {
        .c => &c_files,
        .zig => &zig_files,
    };
}
