//! riptide init: the standard files of forms, written into a project once,
//! and a manifest when the project has none

const std = @import("std");

const standard = @import("../code/standard.zig");
const syntax = @import("../code/syntax.zig");

/// Writes the standard files of the language named in `args` into the
/// directory named, or the current one, leaving any that exists as it is,
/// and `app.manifest` when the directory has no manifest. Returns the
/// program's exit code.
pub fn run(arena: std.mem.Allocator, io: std.Io, args: []const []const u8, out: *std.Io.Writer) !u8 {
    var language: ?syntax.Language = null;
    var dir_path: []const u8 = ".";
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--lang")) {
            i += 1;
            if (i == args.len) {
                try out.writeAll("riptide init: --lang needs a value\n");
                return 2;
            }
            language = std.meta.stringToEnum(syntax.Language, args[i]) orelse {
                try out.print("riptide init: no language \"{s}\"; c and zig are the ones\n", .{args[i]});
                return 2;
            };
        } else if (std.mem.startsWith(u8, arg, "--")) {
            try out.print("riptide init: no option {s}\n", .{arg});
            return 2;
        } else dir_path = arg;
    }
    const lang = language orelse {
        try out.writeAll("riptide init: say the language: --lang c or --lang zig\n");
        return 2;
    };
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, dir_path);
    for (standard.files(lang)) |file| try write(arena, io, dir_path, file, out);
    if (try manifestIn(arena, io, dir_path)) |name| {
        try out.print("{s}: a manifest, so {s} is not written\n", .{ try std.Io.Dir.path.join(arena, &.{ dir_path, name }), standard.manifest.name });
    } else try write(arena, io, dir_path, standard.manifest, out);
    return 0;
}

/// Writes `file` into the directory unless it exists, and says which
fn write(arena: std.mem.Allocator, io: std.Io, dir_path: []const u8, file: standard.File, out: *std.Io.Writer) !void {
    const path = try std.Io.Dir.path.join(arena, &.{ dir_path, file.name });
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = file.text, .flags = .{ .exclusive = true } }) catch |err| switch (err) {
        error.PathAlreadyExists => return out.print("{s}: exists, left as it is\n", .{path}),
        else => |e| return e,
    };
    try out.print("{s}\n", .{path});
}

/// The name of a manifest in the directory, `*.manifest`, if it has one
fn manifestIn(arena: std.mem.Allocator, io: std.Io, dir_path: []const u8) !?[]const u8 {
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind == .file and std.ascii.endsWithIgnoreCase(entry.name, ".manifest")) return try arena.dupe(u8, entry.name);
    }
    return null;
}
