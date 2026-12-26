//! The riptide program: its command line

const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");

const check = @import("commands/check.zig");
const dap_command = @import("commands/dap.zig");
const files = @import("code/files.zig");
const ide = @import("ide/__root__.zig");
const init_command = @import("commands/init.zig");
const mcp_command = @import("commands/mcp.zig");
const package_command = @import("commands/package.zig");
const package_fetch = @import("gui/package_fetch.zig");
const packages = @import("packages/__root__.zig");
const rdi_command = @import("debug/rdi_command.zig");
const resources_command = @import("commands/resources.zig");
const DebugInfo = @import("debug/info/DebugInfo.zig");
const ui_window = @import("gui/ui_window.zig");

const version = @import("build_options").version;
const riptide_version = std.SemanticVersion.parse(version) catch @compileError("the version is not MAJOR.MINOR.PATCH");

/// Where WinHTTP is not, nothing downloads.
const no_fetcher: packages.Job.Fetcher = .{ .get = noFetch };

fn noFetch(_: ?*anyopaque, _: std.mem.Allocator, _: []const u8, _: *std.Io.Writer, _: u64, _: *packages.Job) packages.Job.FetchError!void {
    return error.Failed;
}

const usage =
    \\Usage: riptide [--user FILE] [FOLDER] [NAME.form.zig | NAME.form.c | NAME.dmp]
    \\       riptide check FORM...
    \\       riptide init --lang c|zig [DIR]
    \\       riptide resources [DIR]
    \\       riptide rdi --out:FILE [--threads:N] FILE | --dump FILE
    \\       riptide package check FOLDER | FILE.riptide_package...
    \\       riptide package fetch [--index ADDRESS] [--local FOLDER]
    \\       riptide package list | install NAME | remove NAME [--local FOLDER]
    \\       riptide mcp
    \\       riptide dap dbgeng [--symbols FOLDER]...
    \\       riptide version | help
    \\
    \\Without a command, riptide opens its window, on the project of FOLDER if one
    \\is named (else the working folder), with the form if one is named in a
    \\designer tab, or the crash dump open in the debugger. The window's layout
    \\and key bindings are kept in FILE, by default
    \\%APPDATA%\riptide\default.riptide_user. "ui" before the options is the
    \\same as no command. "check" reads forms as the designer does and says
    \\what keeps one from being read. "init" writes the standard files that forms
    \\use into DIR (or here); a file that exists is left as it is. "resources"
    \\writes the resource script resources.rc of the project in DIR (or here)
    \\from the icons its forms name. "rdi" converts a PDB, or a program or
    \\ELF file with DWARF in it, to the debugger's RDI file, on N threads
    \\(by default one per processor), or writes an RDI file's text dump.
    \\"package check" reads packages' manifests, a folder of
    \\them laid out as the index's or files, and says what keeps any from being
    \\read. "package fetch" clones the package index (ADDRESS, by default
    \\RIPTIDE's) into FOLDER, by default %LOCALAPPDATA%\riptide, or fetches it
    \\again; "install" downloads the newest version of a package the index has,
    \\checks it and unpacks it there; "list" and "remove" are the installed ones.
    \\"mcp" is the relay that a coding agent in a terminal tab of RIPTIDE starts
    \\to reach the window's MCP server, on standard input and output; outside
    \\such a tab it offers no tools.
    \\"dap dbgeng" is a debug adapter on Windows's own Debugger Engine, which the
    \\window starts for a project whose debug_adapter is "dbgeng", on standard
    \\input and output; each FOLDER is laid out as a symbol store.
    \\
;

pub fn main(init: std.process.Init) !u8 {
    var buf: [4096]u8 = undefined;
    var stdout = rstd.io.stdout().writerStreaming(init.io, &buf);
    const out = &stdout.interface;
    defer out.flush() catch {};
    return run(init, out) catch |err| {
        // the reader of the output closed it, as `head` does
        if (err == error.WriteFailed) if (stdout.err) |e| if (e == error.BrokenPipe) return 1;
        return err;
    };
}

fn run(init: std.process.Init, out: *std.Io.Writer) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(arena);
    const args = argv[1..];

    const window_args = if (args.len != 0 and std.mem.eql(u8, args[0], "ui")) args[1..] else args;
    if (window_args.len == 0 or std.mem.eql(u8, window_args[0], "--user") or opens(window_args[0]) or isFolder(io, window_args[0]) or window_args.len != args.len) {
        if (sysinfo.target.os.tag != .windows) {
            try out.writeAll("riptide: the window is for Windows only so far; see \"riptide help\"\n");
            return 1;
        }
        var user_path: ?[]const u8 = null;
        var open: ?[]const u8 = null;
        var folder: ?[]const u8 = null;
        var i: usize = 0;
        while (i < window_args.len) : (i += 1) {
            const a = window_args[i];
            if (std.mem.eql(u8, a, "--user") and i + 1 < window_args.len) {
                i += 1;
                user_path = window_args[i];
            } else if (open == null and opens(a)) {
                open = a;
            } else if (folder == null and isFolder(io, a)) {
                folder = a;
            } else {
                try out.print("riptide: \"{s}\" is neither --user FILE, a folder, a form's file nor a crash dump\n\n{s}", .{ a, usage });
                return 2;
            }
        }
        const user = user_path orelse try ide.user_file.defaultPath(arena, init.environ_map);
        const profiles = try ide.terminal.detect.profiles(arena, init.environ_map, .onDisk(&io));
        return ui_window.run(init.gpa, io, out, user, folder, open, try DebugInfo.defaultRdisDir(arena, init.environ_map), try packages.local.folder(arena, init.environ_map), profiles, init.environ_map, init.environ_map.get("_NT_SYMBOL_PATH"));
    }
    const command = args[0];
    if (std.mem.eql(u8, command, "mcp")) return mcp_command.run(init.gpa, io, init.environ_map);
    if (std.mem.eql(u8, command, "dap")) return dap_command.run(init.gpa, arena, io, args[1..]);
    if (std.mem.eql(u8, command, "check")) return check.run(arena, io, args[1..], out);
    if (std.mem.eql(u8, command, "init")) return init_command.run(arena, io, args[1..], out);
    if (std.mem.eql(u8, command, "resources")) return resources_command.run(arena, io, args[1..], out);
    if (std.mem.eql(u8, command, "rdi")) return rdi_command.run(init.gpa, io, args[1..], out);
    if (std.mem.eql(u8, command, "package")) return package_command.run(arena, io, .{
        .gpa = init.gpa,
        .local = try packages.local.folder(arena, init.environ_map),
        .fetcher = if (sysinfo.target.os.tag == .windows) package_fetch.fetcher else no_fetcher,
        .riptide = riptide_version,
    }, args[1..], out);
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

/// Whether the window opens the file `path`: a form's, or a crash dump.
fn opens(path: []const u8) bool {
    return files.isFormFile(path) or ide.debugger.crash_dump.isDumpFile(path);
}

/// Whether `path` names a folder.
fn isFolder(io: std.Io, path: []const u8) bool {
    var d = std.Io.Dir.cwd().openDir(io, path, .{}) catch return false;
    d.close(io);
    return true;
}
