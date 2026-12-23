//! riptide package fetch, list, install and remove: the index and the store
//! on the command line, each a package job run to its end
//! (`docs/design.md`, "Packages").

const std = @import("std");
const packages = @import("../packages/__root__.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Cache = packages.Cache;
const Job = packages.Job;
const Store = packages.Store;

pub const usage =
    \\riptide package fetch [--index ADDRESS] [--local FOLDER]
    \\       riptide package list [--local FOLDER]
    \\       riptide package install NAME [--local FOLDER]
    \\       riptide package remove NAME [--local FOLDER]
;

/// What the program gives a command: RIPTIDE's local folder by default
/// (none without `LOCALAPPDATA`), what downloads, and its version.
pub const Context = struct {
    gpa: Allocator,
    local: ?[]const u8,
    fetcher: Job.Fetcher,
    riptide: std.SemanticVersion,
};

/// Runs `riptide package ARGS` for the subcommands here; null when
/// `args[0]` is none of them.
pub fn run(arena: Allocator, io: Io, ctx: Context, args: []const []const u8, out: *Io.Writer) !?u8 {
    if (args.len == 0) return null;
    const command = args[0];
    const takes_name = std.mem.eql(u8, command, "install") or std.mem.eql(u8, command, "remove");
    if (!takes_name and !std.mem.eql(u8, command, "fetch") and !std.mem.eql(u8, command, "list")) return null;
    var places: Job.Places = .{ .local = ctx.local orelse "" };
    var name: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--local") and i + 1 < args.len) {
            i += 1;
            places.local = args[i];
        } else if (std.mem.eql(u8, a, "--index") and i + 1 < args.len and std.mem.eql(u8, command, "fetch")) {
            i += 1;
            places.address = args[i];
        } else if (takes_name and name == null) {
            name = a;
        } else return try usageError(out);
    }
    const target = name orelse "";
    if (takes_name and target.len == 0) return try usageError(out);
    if (places.local.len == 0) {
        try out.writeAll("riptide package: LOCALAPPDATA is not set; name the folder with --local\n");
        return 1;
    }
    places.local = try absolute(arena, io, places.local);

    if (std.mem.eql(u8, command, "list")) return try list(arena, io, places.local, out);
    const op: Job.Op = if (std.mem.eql(u8, command, "fetch"))
        .refresh
    else if (std.mem.eql(u8, command, "remove"))
        .{ .remove = target }
    else op: {
        var local = Io.Dir.cwd().openDir(io, places.local, .{}) catch return try noIndex(out);
        defer local.close(io);
        const index = try Cache.read(arena, io, local);
        if (index.entries.len == 0) return try noIndex(out);
        const m = index.newest(target, packages.platform.current, ctx.riptide) orelse {
            try out.print("riptide package: the index has no {s} for {s} that this RIPTIDE reads\n", .{ target, packages.platform.current });
            return 1;
        };
        break :op .{ .install = index.textOf(m) };
    };
    const job = try Job.start(ctx.gpa, io, places, ctx.fetcher, op, null);
    defer job.finish();
    switch (job.wait()) {
        .done => |s| {
            try out.print("{s}\n", .{s});
            return 0;
        },
        .failed => |s| {
            try out.print("riptide package: {s}\n", .{s});
            return 1;
        },
    }
}

fn usageError(out: *Io.Writer) Io.Writer.Error!u8 {
    try out.print("riptide package: {s}\n", .{usage});
    return 2;
}

fn noIndex(out: *Io.Writer) Io.Writer.Error!u8 {
    try out.writeAll("riptide package: no index is cached; run \"riptide package fetch\" first\n");
    return 1;
}

/// `path` made absolute against the working folder, as a job wants it.
fn absolute(arena: Allocator, io: Io, path: []const u8) ![]const u8 {
    if (Io.Dir.path.isAbsolute(path)) return path;
    const cwd = try Io.Dir.cwd().realPathFileAlloc(io, ".", arena);
    return Io.Dir.path.join(arena, &.{ cwd, path });
}

fn list(arena: Allocator, io: Io, local_path: []const u8, out: *Io.Writer) !u8 {
    const root_path = try Io.Dir.path.join(arena, &.{ local_path, "packages" });
    var root = Io.Dir.cwd().openDir(io, root_path, .{ .iterate = true }) catch {
        try out.writeAll("No package is installed\n");
        return 0;
    };
    defer root.close(io);
    const installed = try Store.list(arena, io, root);
    if (installed.len == 0) try out.writeAll("No package is installed\n");
    for (installed) |p| try out.print("{s} {s}, {s}\n", .{ p.manifest.name, p.manifest.version_text, p.manifest.kindName() });
    return 0;
}
