//! The riptide program: its command line

const std = @import("std");
const sysinfo = @import("builtin");

const check = @import("commands/check.zig");
const files = @import("code/files.zig");
const ide = @import("ide/__root__.zig");
const init_command = @import("commands/init.zig");
const ui_window = @import("gui/ui_window.zig");
const window = @import("gui/window.zig");

const version = @import("build_options").version;

const usage =
    \\Usage: riptide [NAME.form.zig | NAME.form.c]
    \\       riptide check FORM...
    \\       riptide init --lang c|zig [DIR]
    \\       riptide ui [--user FILE]
    \\       riptide version | help
    \\
    \\Without a command, riptide opens its window, with the form if one is named.
    \\"check" reads forms as the designer does and says what keeps one from being
    \\read. "init" writes the standard files that forms use into DIR (or here); a
    \\file that exists is left as it is. "ui" opens a window drawn whole by the
    \\interface layer RIPTIDE is moving to, with panels of sample views; their
    \\layout is kept in FILE, by default %APPDATA%\riptide\default.riptide_user.
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(arena);
    const args = argv[1..];

    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buf);
    const out = &stdout.interface;
    defer out.flush() catch {};

    if (args.len == 0 or files.isFormFile(args[0])) {
        if (sysinfo.target.os.tag != .windows) {
            try out.writeAll("riptide: the window is for Windows only so far; see \"riptide help\"\n");
            return 1;
        }
        return window.run(init.gpa, io, if (args.len == 0) null else args[0]);
    }
    const command = args[0];
    if (std.mem.eql(u8, command, "check")) return check.run(arena, io, args[1..], out);
    if (std.mem.eql(u8, command, "init")) return init_command.run(arena, io, args[1..], out);
    if (std.mem.eql(u8, command, "ui")) {
        if (sysinfo.target.os.tag != .windows) {
            try out.writeAll("riptide: the window is for Windows only so far; see \"riptide help\"\n");
            return 1;
        }
        const user_path = if (args.len >= 3 and std.mem.eql(u8, args[1], "--user"))
            args[2]
        else
            try ide.user_file.defaultPath(arena, init.environ_map);
        return ui_window.run(init.gpa, io, out, user_path);
    }
    if (std.mem.eql(u8, command, "version") or std.mem.eql(u8, command, "--version")) {
        try out.print("riptide {s}\n", .{version});
        return 0;
    }
    if (std.mem.eql(u8, command, "help") or std.mem.eql(u8, command, "--help") or std.mem.eql(u8, command, "-h")) {
        try out.writeAll(usage);
        return 0;
    }
    try out.print("riptide: no command \"{s}\"\n\n{s}", .{ command, usage });
    return 2;
}
