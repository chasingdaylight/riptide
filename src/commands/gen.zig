//! riptide gen: forms as code

const std = @import("std");

const Form = @import("../form/Form.zig");
const codegen = @import("../codegen/__root__.zig");
const loading = @import("../form/load.zig");

/// Writes the forms named in `args` as code, and what went wrong to `out`.
/// Returns the program's exit code.
pub fn run(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, args: []const []const u8, out: *std.Io.Writer) !u8 {
    var language: ?codegen.Language = null;
    var out_dir: ?[]const u8 = null;
    var forms: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--lang") or std.mem.eql(u8, arg, "--out")) {
            i += 1;
            if (i == args.len) {
                try out.print("riptide gen: {s} needs a value\n", .{arg});
                return 2;
            }
            if (arg[2] == 'o') {
                out_dir = args[i];
            } else language = std.meta.stringToEnum(codegen.Language, args[i]) orelse {
                try out.print("riptide gen: no language \"{s}\"; c and zig are the ones\n", .{args[i]});
                return 2;
            };
        } else if (std.mem.startsWith(u8, arg, "--")) {
            try out.print("riptide gen: no option {s}\n", .{arg});
            return 2;
        } else try forms.append(arena, arg);
    }
    const lang = language orelse {
        try out.writeAll("riptide gen: say the language: --lang c or --lang zig\n");
        return 2;
    };
    if (forms.items.len == 0) {
        try out.writeAll("riptide gen: name a form file\n");
        return 2;
    }

    const cwd = std.Io.Dir.cwd();
    var failed = false;
    for (forms.items) |path| {
        const form = loading.load(arena, gpa, io, cwd, path, out) catch |err| switch (err) {
            error.InvalidForm => {
                failed = true;
                continue;
            },
            else => |e| return e,
        };
        const dir_path = out_dir orelse std.Io.Dir.path.dirname(path) orelse ".";
        try cwd.createDirPath(io, dir_path);
        for (try codegen.generate(arena, &form, path, lang)) |file| {
            const file_path = try std.Io.Dir.path.join(arena, &.{ dir_path, file.name });
            try cwd.writeFile(io, .{ .sub_path = file_path, .data = file.text });
            try out.print("{s}\n", .{file_path});
        }
    }
    return if (failed) 1 else 0;
}
