//! The terminal profiles found installed (#382), in the order the default
//! is looked for: MSYS2 UCRT64 (emanspeaks's default, as his wezterm
//! settings start it), then Command Prompt, Windows PowerShell,
//! PowerShell 7, Git Bash and WSL, each where its program is in its usual
//! place, found from the environment's folders as Windows Terminal finds
//! its own (PowerShell 7 on `PATH` too, #692); then the coding agents whose programs are on `PATH` (#457).

const std = @import("std");
const Profiles = @import("Profiles.zig");
const Pty = @import("Pty.zig");

const Allocator = std.mem.Allocator;
const Profile = Profiles.Profile;
const Environ = std.process.Environ;
const path = std.Io.Dir.path;

/// Whether a file is there; the window's looks on the disk, tests give
/// their own.
pub const Exists = struct {
    ctx: ?*anyopaque = null,
    func: *const fn (ctx: ?*anyopaque, file: []const u8) bool,

    fn has(self: Exists, file: []const u8) bool {
        return self.func(self.ctx, file);
    }

    /// Looks on the disk with `io`, which outlives it.
    pub fn onDisk(io: *const std.Io) Exists {
        return .{ .ctx = @constCast(io), .func = accessible };
    }

    fn accessible(ctx: ?*anyopaque, file: []const u8) bool {
        const io: *const std.Io = @ptrCast(@alignCast(ctx orelse return false));
        std.Io.Dir.cwd().access(io.*, file, .{}) catch return false;
        return true;
    }
};

/// The profiles found, in `arena`.
pub fn profiles(arena: Allocator, environ: *const Environ.Map, exists: Exists) Allocator.Error![]const Profile {
    const root = environ.get("SystemRoot") orelse "C:\\Windows";
    const drive = environ.get("SystemDrive") orelse "C:";
    const program_files = environ.get("ProgramFiles") orelse "C:\\Program Files";
    var out: std.ArrayList(Profile) = .empty;

    const msys = try std.mem.concat(arena, u8, &.{ drive, "\\msys64\\msys2_shell.cmd" });
    if (exists.has(msys)) try out.append(arena, .{ .name = "MSYS2 UCRT64", .command = try withArgs(arena, msys, "-defterm -here -no-start -ucrt64") });

    const cmd = environ.get("ComSpec") orelse try path.join(arena, &.{ root, "System32", "cmd.exe" });
    try out.append(arena, .{ .name = "Command Prompt", .command = try withArgs(arena, cmd, "") });

    const windows_ps = try path.join(arena, &.{ root, "System32", "WindowsPowerShell", "v1.0", "powershell.exe" });
    if (exists.has(windows_ps)) try out.append(arena, .{ .name = "Windows PowerShell", .command = try withArgs(arena, windows_ps, "") });

    if (try powerShell(arena, environ, program_files, exists)) |pwsh| try out.append(arena, .{ .name = "PowerShell", .command = try withArgs(arena, pwsh, ""), .env = &power_shell_env });

    if (try gitBash(arena, environ, program_files, exists)) |bash| try out.append(arena, .{ .name = "Git Bash", .command = try withArgs(arena, bash, "--login -i") });

    const wsl = try path.join(arena, &.{ root, "System32", "wsl.exe" });
    if (exists.has(wsl)) try out.append(arena, .{ .name = "WSL", .command = try withArgs(arena, wsl, "") });

    // the coding agents (#457), each where its program is on `PATH`
    for (agents) |a| if (try onPath(arena, environ, a.program, exists)) |p| try out.append(arena, .{ .name = a.name, .command = try withArgs(arena, p, ""), .agent = a.agent });
    return out.items;
}

/// PowerShell 7 sends no telemetry from RIPTIDE's terminal (#815); Windows PowerShell has none.
const power_shell_env = [_]Pty.Var{.{ .name = "POWERSHELL_TELEMETRY_OPTOUT", .value = "1" }};

const agents = [_]struct { name: []const u8, program: []const u8, agent: Profiles.Agent }{
    .{ .name = "Claude Code", .program = "claude.exe", .agent = .claude },
    .{ .name = "opencode", .program = "opencode.exe", .agent = .opencode },
};

/// The first `program` in the folders of `PATH`.
pub fn onPath(arena: Allocator, environ: *const Environ.Map, program: []const u8, exists: Exists) Allocator.Error!?[]const u8 {
    const dirs = environ.get("PATH") orelse return null;
    var it = std.mem.tokenizeScalar(u8, dirs, ';');
    while (it.next()) |dir| {
        const file = try path.join(arena, &.{ std.mem.trimEnd(u8, dir, "\\/"), program });
        if (exists.has(file)) return file;
    }
    return null;
}

/// PowerShell 7's `pwsh.exe`: the one on `PATH`, else in the folders its
/// installers and archives use, those Windows Terminal looks in, the
/// Store's alias among them.
fn powerShell(arena: Allocator, environ: *const Environ.Map, program_files: []const u8, exists: Exists) Allocator.Error!?[]const u8 {
    if (try onPath(arena, environ, "pwsh.exe", exists)) |p| return p;
    const usual = [_]struct { ?[]const u8, []const u8 }{
        .{ program_files, "PowerShell\\7" },
        .{ environ.get("ProgramFiles(x86)"), "PowerShell\\7" },
        .{ environ.get("LOCALAPPDATA"), "Microsoft\\powershell" },
        .{ environ.get("LOCALAPPDATA"), "Microsoft\\WindowsApps" },
        .{ environ.get("USERPROFILE"), ".dotnet\\tools" },
        .{ environ.get("USERPROFILE"), "scoop\\shims" },
    };
    for (usual) |u| {
        const file = try path.join(arena, &.{ u[0] orelse continue, u[1], "pwsh.exe" });
        if (exists.has(file)) return file;
    }
    return null;
}

/// Git for Windows' `bin\bash.exe`: in the Program Files folder, else
/// beside the `cmd` folder on `PATH` that has `git.exe`.
fn gitBash(arena: Allocator, environ: *const Environ.Map, program_files: []const u8, exists: Exists) Allocator.Error!?[]const u8 {
    const usual = try path.join(arena, &.{ program_files, "Git", "bin", "bash.exe" });
    if (exists.has(usual)) return usual;
    const dirs = environ.get("PATH") orelse return null;
    var it = std.mem.tokenizeScalar(u8, dirs, ';');
    while (it.next()) |dir| {
        const d = std.mem.trimEnd(u8, dir, "\\/");
        if (!std.ascii.eqlIgnoreCase(path.basename(d), "cmd")) continue;
        if (!exists.has(try path.join(arena, &.{ d, "git.exe" }))) continue;
        const bash = try path.join(arena, &.{ path.dirname(d) orelse continue, "bin", "bash.exe" });
        if (exists.has(bash)) return bash;
    }
    return null;
}

/// `program`, in quotes if it has a space, then `args`.
fn withArgs(arena: Allocator, program: []const u8, args: []const u8) Allocator.Error![]const u8 {
    const quoted = if (std.mem.findScalar(u8, program, ' ') != null) try std.mem.concat(arena, u8, &.{ "\"", program, "\"" }) else program;
    if (args.len == 0) return quoted;
    return std.mem.concat(arena, u8, &.{ quoted, " ", args });
}
