//! The riptide program: its command line

const std = @import("std");
const sysinfo = @import("builtin");

const gen = @import("commands/gen.zig");
const ui_window = @import("gui/ui_window.zig");
const window = @import("gui/window.zig");

const version = @import("build_options").version;

const usage =
    \\Usage: riptide [FORM.rform]
    \\       riptide gen --lang c|zig [--out DIR] FORM.rform...
    \\       riptide ui
    \\       riptide version | help
    \\
    \\Without a command, riptide opens its window, with the form if one is named.
    \\"gen" writes each form as code in the language named, beside the form file
    \\or in DIR. "ui" opens a window drawn whole by the interface layer RIPTIDE is
    \\moving to, showing a demonstration screen.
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

    if (args.len == 0 or std.mem.endsWith(u8, args[0], ".rform")) {
        if (sysinfo.target.os.tag != .windows) {
            try out.writeAll("riptide: the window is for Windows only so far; see \"riptide help\"\n");
            return 1;
        }
        return window.run(init.gpa, io, if (args.len == 0) null else args[0]);
    }
    const command = args[0];
    if (std.mem.eql(u8, command, "gen")) return gen.run(arena, init.gpa, io, args[1..], out);
    if (std.mem.eql(u8, command, "ui")) {
        if (sysinfo.target.os.tag != .windows) {
            try out.writeAll("riptide: the window is for Windows only so far; see \"riptide help\"\n");
            return 1;
        }
        return ui_window.run(init.gpa, io, out);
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
