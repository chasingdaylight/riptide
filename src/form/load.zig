//! Reading a form file from disk

const std = @import("std");

const Form = @import("Form.zig");
const file = @import("file.zig");

pub const Error = error{ InvalidForm, OutOfMemory } || std.Io.Writer.Error;

/// The form in the file at `path`, allocated in `arena`. When the file
/// cannot be read or holds no usable form, `out` gets the reason and the
/// result is `error.InvalidForm`.
pub fn load(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, path: []const u8, out: *std.Io.Writer) Error!Form {
    const bytes = dir.readFileAlloc(io, path, arena, .limited(1 << 24)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try out.print("{s}: cannot read the file: {t}\n", .{ path, err });
            return error.InvalidForm;
        },
    };
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const form = file.parse(arena, gpa, try arena.dupeSentinel(u8, bytes, 0), &diagnostics) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => {
            try out.print("{f}", .{diagnostics.fmt(path)});
            return error.InvalidForm;
        },
    };
    if (form.problem()) |problem| {
        try out.print("{s}: {f}\n", .{ path, problem });
        return error.InvalidForm;
    }
    return form;
}
