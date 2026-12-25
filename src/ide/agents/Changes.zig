//! What the agents changed on disk (#458): the project's files as they
//! were when the first agent's tab started, kept here, and the files that
//! differ from them now, each with its diff, for the Agent Changes view.
//! A file made since diffs against nothing, one deleted against its old
//! text. Files the project's `.gitignore` files name, larger than
//! `max_file`, or holding a zero byte (binary, or UTF-16) are not followed.

const std = @import("std");
const rstd = @import("rstd");
const project = @import("../../project/__root__.zig");
const Stamp = @import("../documents.zig").Stamp;

const Allocator = std.mem.Allocator;
const Io = std.Io;
const diff = rstd.text.diff;
const Line = project.git.diff.Line;
const Changes = @This();

/// Files larger than this are not followed.
pub const max_file = 1 << 20;
/// At most this many files are kept, and this many bytes of them.
pub const max_files = 5000;
pub const max_bytes = 64 << 20;
/// Lines of context around a hunk.
pub const context = 3;

pub const Base = struct {
    /// From the project's folder, as the file list gives it.
    path: []const u8,
    text: []const u8,
    stamp: ?Stamp,
};

pub const Kind = enum { changed, added, deleted };

/// A file that differs from its text at the start.
pub const File = struct {
    /// As the folder's files are listed: absolute where the folder is.
    path: []const u8,
    /// From the folder, with forward slashes.
    name: []const u8,
    kind: Kind,
    before: []const u8,
    after: []const u8,
    /// The diff's lines, hunks and their lines, as the Git Diff tab reads
    /// git's.
    lines: []const Line,
};

gpa: Allocator,
/// The texts at the start, and the folder.
arena: std.heap.ArenaAllocator,
root: []const u8 = "",
started: bool = false,
bases: std.ArrayList(Base) = .empty,
/// The files followed, by their paths in `bases`.
index: std.StringHashMapUnmanaged(usize) = .empty,
/// The last look's files, in `scan_arena`.
scan_arena: std.heap.ArenaAllocator,
files: []const File = &.{},
/// When the files were last looked at, in microseconds; null to look again.
scanned_us: ?i64 = null,
/// The file, or its hunk, asked about putting back.
asking: ?PutBack = null,

/// A file put back as it was at the start, or one of its hunks.
pub const PutBack = struct { path: []u8, hunk: ?usize = null };

pub fn init(gpa: Allocator) Changes {
    return .{ .gpa = gpa, .arena = .init(gpa), .scan_arena = .init(gpa) };
}

pub fn deinit(self: *Changes) void {
    self.arena.deinit();
    self.scan_arena.deinit();
    self.answered();
}

/// Asks about putting back `what`, its path copied.
pub fn ask(self: *Changes, path: []const u8, hunk: ?usize) Allocator.Error!void {
    const owned = try self.gpa.dupe(u8, path);
    self.answered();
    self.asking = .{ .path = owned, .hunk = hunk };
}

/// The question answered or withdrawn.
pub fn answered(self: *Changes) void {
    if (self.asking) |q| self.gpa.free(q.path);
    self.asking = null;
}

/// The text the file of `f` is put back to: as it was, or with the hunk
/// `hunk` of its diff as it was and the others as they are; null to
/// delete it, a file made since.
pub fn putBackText(arena: Allocator, f: File, hunk: ?usize) Allocator.Error!?[]const u8 {
    const h = hunk orelse return if (f.kind == .added) null else f.before;
    var n: usize = 0;
    for (f.lines) |l| n += @intFromBool(l.kind == .hunk);
    const take = try arena.alloc(bool, n);
    for (take, 0..) |*t, i| t.* = i != h;
    return try diff.apply(arena, f.before, f.after, context, take);
}

/// Keeps the files of the folder `root` as they are now, in place of
/// those kept before.
pub fn begin(self: *Changes, io: Io, root: []const u8) Allocator.Error!void {
    _ = self.arena.reset(.retain_capacity);
    _ = self.scan_arena.reset(.retain_capacity);
    const a = self.arena.allocator();
    self.bases = .empty;
    self.index = .empty;
    self.files = &.{};
    self.scanned_us = null;
    self.root = try a.dupe(u8, root);
    self.started = true;
    var dir = Io.Dir.cwd().openDir(io, root, .{}) catch return;
    defer dir.close(io);
    var total: usize = 0;
    var scratch: std.heap.ArenaAllocator = .init(self.gpa);
    defer scratch.deinit();
    var listed: std.heap.ArenaAllocator = .init(self.gpa);
    defer listed.deinit();
    for (try project.files.list(listed.allocator(), io, root)) |p| {
        if (self.bases.items.len >= max_files or total >= max_bytes) break;
        _ = scratch.reset(.retain_capacity);
        const rel = try relative(scratch.allocator(), root, p);
        if (try rstd.text.gitignore.ignoredIn(scratch.allocator(), io, dir, rel)) continue;
        const text = try read(a, io, p) orelse continue;
        total += text.len;
        const kept = try a.dupe(u8, rel);
        try self.index.put(a, kept, self.bases.items.len);
        try self.bases.append(a, .{ .path = kept, .text = text, .stamp = .of(io, p) });
    }
}

/// The files that differ from their texts at the start, looked at again
/// where `now_us` is a second past the last look or the look was asked
/// for.
pub fn scan(self: *Changes, io: Io, now_us: i64) Allocator.Error![]const File {
    if (!self.started) return &.{};
    if (self.scanned_us) |t| if (now_us - t < 1_000_000) return self.files;
    self.scanned_us = now_us;
    _ = self.scan_arena.reset(.retain_capacity);
    const a = self.scan_arena.allocator();
    var out: std.ArrayList(File) = .empty;
    var dir = Io.Dir.cwd().openDir(io, self.root, .{}) catch return &.{};
    defer dir.close(io);
    const paths = try project.files.list(a, io, self.root);
    for (self.bases.items) |*b| {
        const full = try project.Tree.join(a, self.root, b.path);
        const now = Stamp.of(io, full) orelse {
            try out.append(a, try file(a, full, b.path, .deleted, b.text, ""));
            continue;
        };
        if (b.stamp) |was| if (was.size == now.size and was.mtime == now.mtime) continue;
        const text = try read(a, io, full) orelse continue;
        if (std.mem.eql(u8, text, b.text)) {
            // the same again: not read again until it changes
            b.stamp = now;
            continue;
        }
        try out.append(a, try file(a, full, b.path, .changed, b.text, text));
    }
    for (paths) |p| {
        if (out.items.len >= max_files) break;
        const rel = try relative(a, self.root, p);
        if (self.index.contains(rel)) continue;
        if (try rstd.text.gitignore.ignoredIn(a, io, dir, rel)) continue;
        const text = try read(a, io, p) orelse continue;
        try out.append(a, try file(a, p, rel, .added, "", text));
    }
    std.mem.sort(File, out.items, {}, byPath);
    self.files = out.items;
    return self.files;
}

/// The files looked at again at the next `scan`.
pub fn stale(self: *Changes) void {
    self.scanned_us = null;
}

/// The text a file had at the start; null where it was not followed.
pub fn before(self: *const Changes, arena: Allocator, path: []const u8) Allocator.Error!?[]const u8 {
    const i = self.index.get(try relative(arena, self.root, path)) orelse return null;
    return self.bases.items[i].text;
}

fn file(a: Allocator, path: []const u8, name: []const u8, kind: Kind, old: []const u8, new: []const u8) Allocator.Error!File {
    return .{ .path = path, .name = name, .kind = kind, .before = old, .after = new, .lines = try project.git.diff.parse(a, try diff.unified(a, old, new, context)) };
}

fn byPath(_: void, x: File, y: File) bool {
    return std.ascii.lessThanIgnoreCase(x.path, y.path);
}

/// `p` from the folder `root`, with forward slashes, as the `.gitignore`
/// files name paths.
fn relative(a: Allocator, root: []const u8, p: []const u8) Allocator.Error![]const u8 {
    const rel = if (std.mem.startsWith(u8, p, root) and p.len > root.len) std.mem.trimStart(u8, p[root.len..], "/\\") else p;
    const out = try a.dupe(u8, rel);
    std.mem.replaceScalar(u8, out, '\\', '/');
    return out;
}

/// `path`'s bytes in `a`; null where it cannot be read, is too large, or
/// holds a zero byte.
fn read(a: Allocator, io: Io, path: []const u8) Allocator.Error!?[]const u8 {
    const text = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(max_file)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    if (std.mem.findScalar(u8, text, 0) != null) return null;
    return text;
}

test {
    _ = @import("_test/Changes.zig");
}
