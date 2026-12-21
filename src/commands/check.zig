//! riptide check: whether the designer can read forms' files

const std = @import("std");

const files = @import("../code/files.zig");
const read = @import("../code/read.zig");

/// Reads the forms named in `args` and says what keeps any from being read.
/// Returns the program's exit code.
pub fn run(arena: std.mem.Allocator, io: std.Io, args: []const []const u8, out: *std.Io.Writer) !u8 {
    if (args.len == 0) {
        try out.writeAll("riptide check: name a form's file, NAME.form.zig or NAME.form.c\n");
        return 2;
    }
    var failed = false;
    for (args) |path| {
        const where = files.paths(arena, path) catch |err| switch (err) {
            error.NotAFormFile => {
                try out.print("{s}: not a form's file, NAME.form.zig, NAME.form.c or NAME.form.h\n", .{path});
                failed = true;
                continue;
            },
            error.OutOfMemory => return error.OutOfMemory,
        };
        var diagnostic: read.Diagnostic = .{};
        const source = files.load(arena, io, .cwd(), &where, &diagnostic) catch |err| {
            const at = where.paths[@backingInt(diagnostic.part)];
            switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CannotRead => try out.print("{s}: cannot read the file: {s}\n", .{ at, diagnostic.message }),
                error.Unreadable => try out.print("{s}:{d}: {s}\n", .{ at, diagnostic.line, diagnostic.message }),
            }
            failed = true;
            continue;
        };
        try out.print("{s}: {d} controls\n", .{ path, source.form.controls.len });
    }
    return if (failed) 1 else 0;
}
