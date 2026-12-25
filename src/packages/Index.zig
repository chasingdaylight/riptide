//! The index: every manifest of a folder laid out as the index repository's
//! `packages` (`NAME/VERSION.riptide_package`), each read or with why it
//! cannot be, its folder and file name checked against its name and
//! version, as winget checks its manifests' folders.

const std = @import("std");
const Manifest = @import("Manifest.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Version = std.SemanticVersion;

const Index = @This();

/// The most a manifest may hold.
pub const max_manifest_bytes = 64 * 1024;

pub const Entry = struct {
    /// `NAME/VERSION.riptide_package`, from the index's folder.
    path: []const u8,
    result: Manifest.Result,
    /// The manifest's text; empty when it could not be read.
    text: []const u8 = "",
};

/// By path.
entries: []const Entry,

pub const ReadError = Allocator.Error || Io.Dir.Iterator.Error || Io.Dir.OpenError;

/// The manifests of `dir`, in `arena`; a file that cannot be read is an
/// entry that says so. Files without the manifest's ending are passed over.
pub fn readDir(arena: Allocator, io: Io, dir: Io.Dir) ReadError!Index {
    var out: std.ArrayList(Entry) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .directory) continue;
        var sub = try dir.openDir(io, e.name, .{ .iterate = true });
        defer sub.close(io);
        var files = sub.iterate();
        while (try files.next(io)) |f| {
            if (f.kind != .file or !std.mem.endsWith(u8, f.name, Manifest.file_ending)) continue;
            const path = try std.mem.join(arena, "/", &.{ e.name, f.name });
            var text: []const u8 = "";
            const result: Manifest.Result = if (sub.readFileAlloc(io, f.name, arena, .limited(max_manifest_bytes))) |t| r: {
                text = t;
                break :r try readText(arena, path, t);
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.StreamTooLong => .{ .bad = .{ .message = try arena.print("longer than {d} bytes", .{max_manifest_bytes}) } },
                else => .{ .bad = .{ .message = try arena.print("cannot be read: {t}", .{err}) } },
            };
            try out.append(arena, .{ .path = path, .result = result, .text = text });
        }
    }
    std.mem.sort(Entry, out.items, {}, byPath);
    return .{ .entries = out.items };
}

fn byPath(_: void, a: Entry, b: Entry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

/// The manifest of `text`, found at `path` (`NAME/VERSION.riptide_package`,
/// or a longer path ending so): bad when its name or version is not its
/// folder's or its file's.
pub fn readText(arena: Allocator, path: []const u8, text: []const u8) Allocator.Error!Manifest.Result {
    const r = try Manifest.read(arena, text);
    const m = switch (r) {
        .ok => |m| m,
        .bad => return r,
    };
    const file = std.Io.Dir.path.basename(path);
    const stem = file[0 .. file.len - @min(file.len, Manifest.file_ending.len)];
    if (!std.mem.endsWith(u8, file, Manifest.file_ending) or !std.mem.eql(u8, stem, m.version_text))
        return .{ .bad = .{ .message = try arena.print("the file is not named for its version: {s}{s}", .{ m.version_text, Manifest.file_ending }) } };
    const folder = std.Io.Dir.path.basename(std.Io.Dir.path.dirname(path) orelse "");
    if (!std.mem.eql(u8, folder, m.name))
        return .{ .bad = .{ .message = try arena.print("the folder is not named for the package: {s}", .{m.name}) } };
    return r;
}

/// The newest version of `name` that has a download for `platform` and
/// that `riptide` reads; null when there is none.
pub fn newest(self: *const Index, name: []const u8, platform: []const u8, riptide: Version) ?*const Manifest {
    var best: ?*const Manifest = null;
    for (self.entries) |*e| {
        const m = switch (e.result) {
            .ok => |*m| m,
            .bad => continue,
        };
        if (!std.mem.eql(u8, m.name, name) or m.download(platform) == null) continue;
        if (m.riptide.order(riptide) == .gt) continue;
        if (best) |b| if (m.version.order(b.version) != .gt) continue;
        best = m;
    }
    return best;
}

/// The text of `m`, a manifest of this index.
pub fn textOf(self: *const Index, m: *const Manifest) []const u8 {
    for (self.entries) |*e| switch (e.result) {
        .ok => |*ok| if (ok == m) return e.text,
        .bad => {},
    };
    return "";
}

/// The packages' names, each once, in order.
pub fn names(self: *const Index, arena: Allocator) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (self.entries) |e| {
        const m = switch (e.result) {
            .ok => |m| m,
            .bad => continue,
        };
        if (out.items.len != 0 and std.mem.eql(u8, out.items[out.items.len - 1], m.name)) continue;
        try out.append(arena, m.name);
    }
    return out.items;
}
