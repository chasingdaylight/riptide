//! What a language server is told of the project, so that it reads the
//! project as its build does (#212): ZLS the project's Zig, in its
//! initialization options (`zig_exe_path`), where the setting is a path;
//! clangd the folder of the project's compilation database
//! (`--compile-commands-dir`) and the compilers its commands name, which it
//! may then ask for their headers (`--query-driver`), and whether it is to
//! run clang-tidy (#489).

const std = @import("std");
const project_mod = @import("../project/__root__.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Language = project_mod.Settings.Language;
const Project = project_mod.Project;
const Value = std.json.Value;

pub const Setup = struct {
    /// After the program's own arguments.
    arguments: []const []const u8 = &.{},
    /// `initializationOptions`; null for none.
    options: ?Value = null,
};

/// What the server of `lang` is started with for `p`, whose folder is
/// `root` (absolute), in `arena`; `database` is the folder of clangd's
/// compilation database (`clangd_database.zig`).
pub fn of(arena: Allocator, lang: Language, p: *const Project, root: []const u8, database: []const u8) Allocator.Error!Setup {
    switch (lang) {
        .zig => {
            // ZLS takes an absolute path, and looks for `zig` on `PATH` itself
            const exe = try programPath(arena, p.settings.zig, root);
            if (!Io.Dir.path.isAbsolute(exe)) return .{};
            var o: std.json.ObjectMap = .empty;
            try o.put(arena, "zig_exe_path", .{ .string = exe });
            return .{ .options = .{ .object = o } };
        },
        .c => {
            var args: std.ArrayList([]const u8) = .empty;
            // clang-tidy is on in clangd unless it is told
            if (!p.settings.analysis.contains(.clang_tidy)) try args.append(arena, no_tidy);
            const db = p.compile_commands orelse return .{ .arguments = args.items };
            try args.append(arena, try arena.print("--compile-commands-dir={s}", .{database}));
            // in a database of its own, `zig cc` is not a driver any more
            const globs = try driverGlobs(arena, db.entries, root, !std.mem.eql(u8, database, root));
            if (globs.len != 0) try args.append(arena, try arena.print("--query-driver={s}", .{globs}));
            return .{ .arguments = args.items };
        },
    }
}

const no_tidy = "--clang-tidy=0";

/// What `of` reads of the settings, in `arena`, which restart the server when
/// it changes; clangd reads a database that changes again itself.
pub fn key(arena: Allocator, lang: Language, p: *const Project, database: []const u8) Allocator.Error![]const u8 {
    return switch (lang) {
        .zig => p.settings.zig,
        .c => std.mem.concat(arena, u8, &.{ if (p.compile_commands != null) database else "", if (p.settings.analysis.contains(.clang_tidy)) "" else no_tidy }),
    };
}

/// The program a setting names: a relative path is from the project's
/// folder `root`, and a bare name is looked for on `PATH`.
pub fn programPath(arena: Allocator, command: []const u8, root: []const u8) Allocator.Error![]const u8 {
    if (Io.Dir.path.isAbsolute(command) or std.mem.findAny(u8, command, "/\\") == null) return command;
    return Io.Dir.path.resolveAlloc(arena, &.{ root, command });
}

/// The compilers of `entries` as clangd's globs, between commas: a path
/// made absolute as clangd makes it, with forward slashes; a bare name, which
/// clangd finds on `PATH`, in any folder, also with `.exe` after it.
/// `zig cc` is left out where `skip_zig`.
fn driverGlobs(arena: Allocator, entries: []const project_mod.CompileCommands.Entry, root: []const u8, skip_zig: bool) Allocator.Error![]const u8 {
    var seen: std.ArrayList([]const u8) = .empty;
    for (entries) |e| {
        if (e.args.len == 0 or (skip_zig and project_mod.zig_cc.isZigCc(e.args))) continue;
        const driver = e.args[0];
        var globs: [2][]const u8 = undefined;
        var n: usize = 0;
        if (std.mem.findAny(u8, driver, "/\\") != null) {
            const full = try Io.Dir.path.resolveAlloc(arena, &.{ root, e.directory, driver });
            std.mem.replaceScalar(u8, full, '\\', '/');
            globs[0] = full;
            n = 1;
        } else {
            globs[0] = try arena.print("**/{s}", .{driver});
            n = 1;
            if (!std.ascii.endsWithIgnoreCase(driver, ".exe")) {
                globs[1] = try arena.print("**/{s}.exe", .{driver});
                n = 2;
            }
        }
        for (globs[0..n]) |g| {
            const known = for (seen.items) |s| {
                if (std.mem.eql(u8, s, g)) break true;
            } else false;
            if (!known) try seen.append(arena, g);
        }
    }
    return std.mem.join(arena, ",", seen.items);
}
