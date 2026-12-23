//! The installed packages: a folder (`%LOCALAPPDATA%\riptide\packages`)
//! holding `NAME/VERSION/` for each, with what its download gave and the
//! manifest it was installed from (`package.riptide_package`), so that what
//! is installed is read without the index. A package is installed whole or
//! not at all: unpacked into `NAME/VERSION.partial`, then renamed.

const std = @import("std");
const Manifest = @import("Manifest.zig");
const Index = @import("Index.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;

/// The manifest's file in an installed package's folder.
pub const manifest_name = "package.riptide_package";
const partial_ending = ".partial";

pub const Installed = struct {
    /// `NAME/VERSION`, from the store's folder.
    path: []const u8,
    manifest: Manifest,
};

pub const ListError = Allocator.Error || Io.Dir.Iterator.Error || Io.Dir.OpenError;

/// What `root` holds, by name; a folder whose manifest cannot be read, or
/// is not named for it, is passed over, as is an install not finished.
pub fn list(arena: Allocator, io: Io, root: Io.Dir) ListError![]const Installed {
    var out: std.ArrayList(Installed) = .empty;
    var it = root.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .directory) continue;
        var sub = root.openDir(io, e.name, .{ .iterate = true }) catch continue;
        defer sub.close(io);
        var versions = sub.iterate();
        while (try versions.next(io)) |v| {
            if (v.kind != .directory or std.mem.endsWith(u8, v.name, partial_ending)) continue;
            const path = try std.mem.join(arena, "/", &.{ e.name, v.name });
            const manifest_path = try std.mem.join(arena, "/", &.{ v.name, manifest_name });
            const text = sub.readFileAlloc(io, manifest_path, arena, .limited(Index.max_manifest_bytes)) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => continue,
            };
            // the manifest's own folder names are checked as the index's are
            const named = try std.mem.concat(arena, u8, &.{ path, Manifest.file_ending });
            switch (try Index.readText(arena, named, text)) {
                .ok => |m| try out.append(arena, .{ .path = path, .manifest = m }),
                .bad => continue,
            }
        }
    }
    std.mem.sort(Installed, out.items, {}, byPath);
    return out.items;
}

fn byPath(_: void, a: Installed, b: Installed) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

/// The installed package `name`; null when it is not installed.
pub fn find(installed: []const Installed, name: []const u8) ?*const Installed {
    for (installed) |*i| if (std.mem.eql(u8, i.manifest.name, name)) return i;
    return null;
}

/// The first installed package, by name, with a server for `language`.
pub fn serverFor(installed: []const Installed, language: []const u8) ?*const Installed {
    for (installed) |*i| {
        const ls = i.manifest.language_server orelse continue;
        if (std.mem.eql(u8, ls.language, language)) return i;
    }
    return null;
}

pub const CheckError = error{ WrongSize, WrongHash, CannotRead };

/// Whether `sub_path` of `dir` is the file `d` names: its size and its
/// SHA-256.
pub fn checkFile(io: Io, dir: Io.Dir, sub_path: []const u8, d: Manifest.Download) CheckError!void {
    var file = dir.openFile(io, sub_path, .{}) catch return error.CannotRead;
    defer file.close(io);
    var reader_buf: [4096]u8 = undefined;
    var reader = file.reader(io, &reader_buf);
    var buf: [64 * 1024]u8 = undefined;
    var hash: Sha256 = .init(.{});
    var size: u64 = 0;
    while (true) {
        const n = reader.interface.readSliceShort(&buf) catch return error.CannotRead;
        if (n == 0) break;
        size += n;
        if (size > d.size) return error.WrongSize;
        hash.update(buf[0..n]);
    }
    if (size != d.size) return error.WrongSize;
    if (!std.mem.eql(u8, &hash.finalResult(), &d.sha256)) return error.WrongHash;
}

pub const InstallError = CheckError || error{
    /// The manifest has no download for the platform.
    NoDownload,
    /// The download is not a ZIP archive that can be unpacked.
    CannotUnpack,
    /// What the manifest names is not in what was unpacked.
    Missing,
    CannotWrite,
};

/// Installs the package of `m` (whose text is `manifest_text`) for
/// `platform` from its download, `file` of `dir`, checked first; any other
/// version of it is removed after. Nothing is left of a failed install.
pub fn install(arena: Allocator, io: Io, root: Io.Dir, m: *const Manifest, manifest_text: []const u8, platform: []const u8, dir: Io.Dir, file: []const u8) (Allocator.Error || InstallError)!void {
    const d = m.download(platform) orelse return error.NoDownload;
    try checkFile(io, dir, file, d);
    const final = try std.mem.join(arena, "/", &.{ m.name, m.version_text });
    const partial = try std.mem.concat(arena, u8, &.{ final, partial_ending });
    root.deleteTree(io, partial) catch return error.CannotWrite;
    var dest = root.createDirPathOpen(io, partial, .{}) catch return error.CannotWrite;
    errdefer root.deleteTree(io, partial) catch {};
    {
        defer dest.close(io);
        try unpack(io, d, dir, file, dest);
        if (try missing(arena, io, dest, m)) return error.Missing;
        dest.writeFile(io, .{ .sub_path = manifest_name, .data = manifest_text }) catch return error.CannotWrite;
    }
    root.deleteTree(io, final) catch return error.CannotWrite;
    root.rename(partial, root, final, io) catch return error.CannotWrite;
    try removeOthers(arena, io, root, m.name, m.version_text);
}

fn unpack(io: Io, d: Manifest.Download, dir: Io.Dir, file: []const u8, dest: Io.Dir) InstallError!void {
    switch (d.format) {
        .zip => {
            var f = dir.openFile(io, file, .{}) catch return error.CannotRead;
            defer f.close(io);
            var buf: [4096]u8 = undefined;
            var reader = f.reader(io, &buf);
            std.zip.extract(dest, &reader, .{}) catch return error.CannotUnpack;
        },
        .file => {
            const name = std.Io.Dir.path.basename(urlPath(d.url));
            dir.copyFile(file, dest, name, io, .{}) catch return error.CannotWrite;
        },
    }
}

/// The path of `url`, without its query.
fn urlPath(url: []const u8) []const u8 {
    const end = std.mem.findAny(u8, url, "?#") orelse url.len;
    return url[0..end];
}

/// Whether what `m` names (its server's program, its theme's or font's file) is
/// missing from `dir`.
fn missing(arena: Allocator, io: Io, dir: Io.Dir, m: *const Manifest) Allocator.Error!bool {
    var names: std.ArrayList([]const u8) = .empty;
    if (m.language_server) |ls| try names.append(arena, ls.command);
    if (m.theme) |t| try names.append(arena, t.file);
    if (m.font) |f| try names.append(arena, f.file);
    for (names.items) |n| {
        const st = dir.statFile(io, n, .{}) catch return true;
        if (st.kind != .file) return true;
    }
    return false;
}

/// Removes the versions of `name` other than `keep`.
fn removeOthers(arena: Allocator, io: Io, root: Io.Dir, name: []const u8, keep: []const u8) (Allocator.Error || InstallError)!void {
    var sub = root.openDir(io, name, .{ .iterate = true }) catch return error.CannotWrite;
    defer sub.close(io);
    var gone: std.ArrayList([]const u8) = .empty;
    var it = sub.iterate();
    while (it.next(io) catch return error.CannotWrite) |e| {
        if (!std.mem.eql(u8, e.name, keep)) try gone.append(arena, try arena.dupe(u8, e.name));
    }
    for (gone.items) |g| sub.deleteTree(io, g) catch return error.CannotWrite;
}

/// Removes the package `name`, every version of it.
pub fn remove(io: Io, root: Io.Dir, name: []const u8) error{CannotWrite}!void {
    root.deleteTree(io, name) catch return error.CannotWrite;
}

/// The absolute path of an installed package's file `inner`, in `arena`, with the
/// platform's separators.
pub fn filePath(arena: Allocator, root_path: []const u8, installed: *const Installed, inner: []const u8) Allocator.Error![]const u8 {
    const path = try std.Io.Dir.path.join(arena, &.{ root_path, installed.path, inner });
    std.mem.replaceScalar(u8, path, '/', std.Io.Dir.path.sep);
    return path;
}
