//! The index on the user's machine (emanspeaks, 2026-12-22; #400): a
//! shallow git clone of the index repository, `index` in RIPTIDE's local
//! folder, refreshed by fetching `main` again at depth 1; or, where git is
//! not installed, the repository's archive of `main` unpacked there. Either
//! way the manifests are in `index/packages`.

// cspell:ignore pkgs

const std = @import("std");
const Index = @import("Index.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// The index repository, where the user's `package_index` names none.
pub const default_address = "https://github.com/chasingdaylight/riptide-pkgs";
/// The folder of the clone, and of an unpacked archive, in RIPTIDE's.
pub const folder = "index";
const partial = "index.partial";

/// The manifests of the cache under `parent` (RIPTIDE's local folder); an
/// empty index when there is none yet.
pub fn read(arena: Allocator, io: Io, parent: Io.Dir) Index.ReadError!Index {
    var dir = parent.openDir(io, folder ++ "/packages", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return .{ .entries = &.{} },
        else => return err,
    };
    defer dir.close(io);
    return Index.readDir(arena, io, dir);
}

/// The address of `address`'s archive of `main`, as GitHub serves it;
/// null for an address that is not a GitHub repository's.
pub fn archiveUrl(arena: Allocator, address: []const u8) Allocator.Error!?[]const u8 {
    const host = "https://github.com/";
    if (!std.ascii.startsWithIgnoreCase(address, host)) return null;
    var repo = std.mem.trimEnd(u8, address[host.len..], "/");
    if (std.mem.endsWith(u8, repo, ".git")) repo = repo[0 .. repo.len - 4];
    const slash = std.mem.findScalar(u8, repo, '/') orelse return null;
    if (slash == 0 or slash + 1 == repo.len or std.mem.findScalarPos(u8, repo, slash + 1, '/') != null) return null;
    return try arena.print("{s}{s}/archive/refs/heads/main.zip", .{ host, repo });
}

pub const GitError = error{
    /// No git could be started.
    NoGit,
    /// git ran and failed; the message says why.
    GitFailed,
    CannotWrite,
} || Allocator.Error;

/// Clones `address` into the cache under `parent_path` (absolute), or
/// fetches `main` again where it is a clone already. `message` gets what
/// git wrote when it fails.
pub fn fetchWithGit(arena: Allocator, io: Io, parent_path: []const u8, address: []const u8, message: *[]const u8) GitError!void {
    var parent = Io.Dir.cwd().createDirPathOpen(io, parent_path, .{}) catch return error.CannotWrite;
    defer parent.close(io);
    const index_path = try Io.Dir.path.join(arena, &.{ parent_path, folder });
    if (isClone(io, parent)) {
        // from the address, which may have changed since the clone
        try git(arena, io, index_path, &.{ "fetch", "-q", "--depth", "1", address, "main" }, message);
        // the cache is RIPTIDE's alone: it takes what was fetched as it is
        try git(arena, io, index_path, &.{ "reset", "-q", "--hard", "FETCH_HEAD" }, message);
        return;
    }
    parent.deleteTree(io, partial) catch return error.CannotWrite;
    errdefer parent.deleteTree(io, partial) catch {};
    try git(arena, io, parent_path, &.{ "clone", "-q", "--depth", "1", "--branch", "main", "--single-branch", address, partial }, message);
    try replace(io, parent, partial);
}

fn isClone(io: Io, parent: Io.Dir) bool {
    const st = parent.statFile(io, folder ++ "/.git", .{}) catch return false;
    return st.kind == .directory;
}

/// Runs git in `cwd`, as the Git view does: no window, no optional lock.
fn git(arena: Allocator, io: Io, cwd: []const u8, args: []const []const u8, message: *[]const u8) GitError!void {
    const argv = try std.mem.concat(arena, []const u8, &.{ &.{ "git", "--no-optional-locks", "-c", "core.autocrlf=false" }, args });
    const r = std.process.run(arena, io, .{ .argv = argv, .cwd = .{ .path = cwd } }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return error.NoGit,
        else => {
            message.* = try arena.print("git could not be started: {t}", .{err});
            return error.NoGit;
        },
    };
    switch (r.term) {
        .exited => |code| if (code == 0) return,
        else => {},
    }
    message.* = std.mem.trim(u8, r.stderr, " \r\n");
    return error.GitFailed;
}

pub const ArchiveError = error{
    /// Not a ZIP archive of a repository with a `packages` folder.
    NotAnIndex,
    CannotWrite,
} || Allocator.Error;

/// Unpacks the repository's archive (`zip` of `dir`, which GitHub makes
/// with one top folder, `riptide-pkgs-main/`) as the cache under `parent`.
pub fn fromArchive(arena: Allocator, io: Io, parent: Io.Dir, dir: Io.Dir, zip: []const u8) ArchiveError!void {
    parent.deleteTree(io, partial) catch return error.CannotWrite;
    var dest = parent.createDirPathOpen(io, partial, .{ .open_options = .{ .iterate = true } }) catch return error.CannotWrite;
    defer parent.deleteTree(io, partial) catch {};
    defer dest.close(io);
    {
        var f = dir.openFile(io, zip, .{}) catch return error.NotAnIndex;
        defer f.close(io);
        var buf: [4096]u8 = undefined;
        var reader = f.reader(io, &buf);
        std.zip.extract(dest, &reader, .{}) catch return error.NotAnIndex;
    }
    // the one top folder that holds `packages`
    var top: ?[]const u8 = null;
    var it = dest.iterate();
    while (it.next(io) catch return error.NotAnIndex) |e| {
        if (e.kind != .directory) continue;
        if (top != null) return error.NotAnIndex;
        top = try arena.dupe(u8, e.name);
    }
    const name = top orelse return error.NotAnIndex;
    const packages = try Io.Dir.path.join(arena, &.{ name, "packages" });
    const st = dest.statFile(io, packages, .{}) catch return error.NotAnIndex;
    if (st.kind != .directory) return error.NotAnIndex;
    try replace(io, parent, try Io.Dir.path.join(arena, &.{ partial, name }));
}

/// Puts `from` (a folder of `parent`) in the cache's place.
fn replace(io: Io, parent: Io.Dir, from: []const u8) error{CannotWrite}!void {
    parent.deleteTree(io, folder) catch return error.CannotWrite;
    parent.rename(from, parent, folder, io) catch return error.CannotWrite;
}
