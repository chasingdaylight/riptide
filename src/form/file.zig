//! The form file: a form as ZON text

const std = @import("std");

const Form = @import("Form.zig");

/// The extension of a form file
pub const extension = ".rform";

/// The form `source` holds; its strings are allocated in `arena`.
/// On `error.ParseZon`, `diagnostics` says what is wrong and where.
pub fn parse(
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    source: [:0]const u8,
    diagnostics: *std.zon.parse.Diagnostics,
) error{ OutOfMemory, ParseZon }!Form {
    return std.zon.parse.fromSlice(Form, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = diagnostics,
    });
}

/// Writes `form` as the text of a form file
pub fn write(form: *const Form, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try std.zon.stringify.serialize(form.*, .{ .emit_default_optional_fields = false }, writer);
    try writer.writeByte('\n');
}

/// The name of a form's file without its directory and extension:
/// what the generated files are named after
pub fn stem(path: []const u8) []const u8 {
    const base = std.Io.Dir.path.basename(path);
    return if (std.mem.endsWith(u8, base, extension)) base[0 .. base.len - extension.len] else std.Io.Dir.path.stem(base);
}
