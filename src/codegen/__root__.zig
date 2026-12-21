//! Code generation: a form as source files in the project's language

const std = @import("std");

const Form = @import("../form/Form.zig");
const form_file = @import("../form/file.zig");
const c = @import("c.zig");
const zig = @import("zig.zig");

/// A language RIPTIDE writes forms in
pub const Language = enum { c, zig };

/// A generated file
pub const Output = struct {
    /// Its name, to be written beside the form file
    name: []const u8,
    text: []const u8,
};

/// The files that define `form` in `language`, named after the form file at
/// `form_path`; everything is allocated in `arena`. `form` has no `Form.problem`.
pub fn generate(arena: std.mem.Allocator, form: *const Form, form_path: []const u8, language: Language) error{OutOfMemory}![]const Output {
    const stem = form_file.stem(form_path);
    const base = std.Io.Dir.path.basename(form_path);
    var first: std.Io.Writer.Allocating = .init(arena);
    var second: std.Io.Writer.Allocating = .init(arena);
    switch (language) {
        .c => {
            const header_name = try arena.print("{s}.gen.h", .{stem});
            c.header(arena, form, base, &first.writer) catch return error.OutOfMemory;
            c.source(arena, form, base, header_name, &second.writer) catch return error.OutOfMemory;
            return arena.dupe(Output, &.{
                .{ .name = header_name, .text = first.written() },
                .{ .name = try arena.print("{s}.gen.c", .{stem}), .text = second.written() },
            });
        },
        .zig => {
            zig.source(arena, form, base, &first.writer) catch return error.OutOfMemory;
            return arena.dupe(Output, &.{
                .{ .name = try arena.print("{s}.gen.zig", .{stem}), .text = first.written() },
            });
        },
    }
}

test {
    _ = @import("common.zig");
    _ = @import("_test/generate.zig");
}
