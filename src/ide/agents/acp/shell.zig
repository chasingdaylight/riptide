//! The shell an ACP agent's command is handed to as one line (#534;
//! emanspeaks, 2026-12-23, #553), so that pipes, redirects and built-ins
//! work: the default terminal profile's, or Command Prompt where that is
//! no shell this knows. The profile's own arguments are kept but those
//! that make it interactive. MSYS2's profile starts its shell through a
//! batch file, where `cmd.exe` would read the line first, so its Bash is
//! started directly with the variables that the batch file sets.

const std = @import("std");
const launch = @import("../launch.zig");
const Profiles = @import("../../terminal/Profiles.zig");
const Pty = @import("../../terminal/Pty.zig");
const split = @import("../../../project/CompileCommands.zig").split;

const Allocator = std.mem.Allocator;
const path = std.Io.Dir.path;

const Kind = enum { cmd, powershell, posix, msys2, wsl };

/// A shell: its profile's name and words.
pub const Shell = struct {
    name: []const u8,
    kind: Kind,
    argv: []const []const u8,
};

/// What a line is started as: a command line for Windows, and the
/// variables the shell needs beside the agent's.
pub const Run = struct { command: []const u8, env: []const Pty.Var = &.{} };

/// The shell of the default profile of `p`.
pub fn of(arena: Allocator, p: *const Profiles) Allocator.Error!Shell {
    const profile = p.default();
    const argv = try split(arena, profile.command);
    if (profile.agent == null and argv.len != 0) if (kindOf(argv[0])) |k| return .{ .name = profile.name, .kind = k, .argv = argv };
    return .{ .name = Profiles.fallback.name, .kind = .cmd, .argv = try arena.dupe([]const u8, &.{Profiles.fallback.command}) };
}

fn kindOf(program: []const u8) ?Kind {
    const base = path.basename(program);
    if (std.ascii.eqlIgnoreCase(base, "msys2_shell.cmd")) return .msys2;
    const stem = if (std.ascii.endsWithIgnoreCase(base, ".exe")) base[0 .. base.len - 4] else base;
    const known = [_]struct { []const u8, Kind }{
        .{ "cmd", .cmd },    .{ "powershell", .powershell }, .{ "pwsh", .powershell }, .{ "wsl", .wsl },
        .{ "bash", .posix }, .{ "sh", .posix },              .{ "zsh", .posix },       .{ "dash", .posix },
        .{ "ksh", .posix },
    };
    for (known) |k| if (std.ascii.eqlIgnoreCase(stem, k[0])) return k[1];
    return null;
}

/// The agent's `command` and `args` as one line for `sh`: the command as
/// it is where it has no arguments, since it may be a whole line; else
/// each a word, quoted where that shell would read it otherwise.
pub fn line(arena: Allocator, sh: Shell, command: []const u8, args: []const []const u8) Allocator.Error![]const u8 {
    if (args.len == 0) return command;
    var out: std.ArrayList(u8) = .empty;
    const first = try word(arena, sh.kind, command);
    // PowerShell runs a quoted word only when called
    if (sh.kind == .powershell and first[0] == '\'') try out.appendSlice(arena, "& ");
    try out.appendSlice(arena, first);
    for (args) |a| {
        try out.append(arena, ' ');
        try out.appendSlice(arena, try word(arena, sh.kind, a));
    }
    return out.items;
}

fn word(arena: Allocator, kind: Kind, w: []const u8) Allocator.Error![]const u8 {
    switch (kind) {
        .cmd => {
            if (w.len != 0 and std.mem.findAny(u8, w, " \t\r\n\"&|<>^(),;=") == null) return w;
            return launch.quoteArg(arena, w);
        },
        .powershell, .posix, .msys2, .wsl => {
            var plain = w.len != 0;
            for (w) |c| plain = plain and (std.ascii.isAlphanumeric(c) or std.mem.findScalar(u8, "-_./:+", c) != null or (kind == .powershell and c == '\\'));
            if (plain) return w;
            const escaped = if (kind == .powershell) "''" else "'\\''";
            return std.mem.concat(arena, u8, &.{ "'", try std.mem.replaceOwned(u8, arena, w, "'", escaped), "'" });
        },
    }
}

/// `text`, one line for `sh`, as what to start.
pub fn run(arena: Allocator, sh: Shell, text: []const u8) Allocator.Error!Run {
    var out: std.ArrayList(u8) = .empty;
    const rest = sh.argv[1..];
    if (sh.kind == .msys2) {
        const bash = try path.join(arena, &.{ path.dirname(sh.argv[0]) orelse "", "usr", "bin", "bash.exe" });
        try out.print(arena, "{s} -l -c {s}", .{ try launch.quoteArg(arena, bash), try launch.quoteArg(arena, text) });
        return .{ .command = out.items, .env = try msys2Env(arena, rest) };
    }
    try out.appendSlice(arena, try launch.quoteArg(arena, sh.argv[0]));
    for (rest) |a| {
        const interactive = switch (sh.kind) {
            .posix => std.mem.eql(u8, a, "-i") or std.mem.eql(u8, a, "--interactive"),
            .cmd => std.ascii.eqlIgnoreCase(a, "/k"),
            .powershell => std.ascii.eqlIgnoreCase(a, "-NoExit"),
            .msys2, .wsl => false,
        };
        if (!interactive) try out.print(arena, " {s}", .{try launch.quoteArg(arena, a)});
    }
    switch (sh.kind) {
        // with /s, all between the first and the last quote is the line as it is
        .cmd => try out.print(arena, " /s /c \"{s}\"", .{text}),
        .powershell => try out.print(arena, " -Command {s}", .{try launch.quoteArg(arena, text)}),
        .posix => try out.print(arena, " -c {s}", .{try launch.quoteArg(arena, text)}),
        .wsl => try out.print(arena, " --exec bash -l -c {s}", .{try launch.quoteArg(arena, text)}),
        .msys2 => unreachable,
    }
    return .{ .command = out.items };
}

/// The variables `msys2_shell.cmd` sets for its arguments: the environment
/// (`-ucrt64` and the like), the folder kept, and Windows' `PATH` taken
/// where the profile asks for it.
fn msys2Env(arena: Allocator, args: []const []const u8) Allocator.Error![]const Pty.Var {
    const systems = [_][]const u8{ "MSYS", "MINGW32", "MINGW64", "UCRT64", "CLANG64", "CLANGARM64" };
    var out: std.ArrayList(Pty.Var) = .empty;
    var system: []const u8 = "MSYS";
    var whole_path = false;
    for (args) |a| {
        const name = std.mem.trimStart(u8, a, "-");
        for (systems) |s| if (std.ascii.eqlIgnoreCase(name, s)) {
            system = s;
        };
        whole_path = whole_path or std.ascii.eqlIgnoreCase(name, "full-path") or std.ascii.eqlIgnoreCase(name, "use-full-path");
    }
    // cspell:ignore MSYSTEM CHERE
    try out.append(arena, .{ .name = "MSYSTEM", .value = system });
    try out.append(arena, .{ .name = "CHERE_INVOKING", .value = "1" });
    if (whole_path) try out.append(arena, .{ .name = "MSYS2_PATH_TYPE", .value = "inherit" });
    return out.items;
}

test {
    _ = @import("_test/shell.zig");
}
