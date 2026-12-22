//! A project's folder as a tree: each folder read when it is first opened,
//! folders first, then files, by name; entries beginning with a dot left
//! out. Read again on request, keeping which folders are open.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const path = Io.Dir.path;

const Tree = @This();

pub const Node = struct {
    name: []const u8,
    is_dir: bool,
    open: bool = false,
    /// Whether its entries have been read; set when a read failed too.
    loaded: bool = false,
    failed: bool = false,
    children: []Node = &.{},
};

/// A node shown: its depth below the root's entries and its path.
pub const Row = struct { node: *Node, depth: usize, path: []const u8 };

arena: std.heap.ArenaAllocator,
/// The folder, as given.
root_path: []const u8,
root: Node,
/// Read the folders again at the next `rows`.
stale: bool = false,

/// The tree of the folder `root_path`, which it copies, unread.
pub fn init(gpa: Allocator, root_path: []const u8) Allocator.Error!Tree {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const kept = try arena.allocator().dupe(u8, root_path);
    return .{ .arena = arena, .root_path = kept, .root = .{ .name = kept, .is_dir = true, .open = true } };
}

pub fn deinit(self: *Tree) void {
    self.arena.deinit();
}

/// The path of `name` in the folder `dir`, a path in the tree; the root's
/// own entries need no prefix when the root is the working folder.
pub fn join(arena: Allocator, dir: []const u8, name: []const u8) Allocator.Error![]const u8 {
    if (dir.len == 0 or std.mem.eql(u8, dir, ".")) return arena.dupe(u8, name);
    return path.join(arena, &.{ dir, name });
}

/// The rows shown: the entries of each open folder after it, read as
/// they are first shown, or again when the tree is stale; paths in `arena`.
pub fn rows(self: *Tree, arena: Allocator, io: ?Io) Allocator.Error![]const Row {
    var out: std.ArrayList(Row) = .empty;
    if (io) |i| if (self.stale) try self.reload(i);
    if (io) |i| try self.load(i, &self.root, self.root_path);
    try self.collect(arena, io, &out, &self.root, self.root_path, 0);
    return out.items;
}

fn collect(self: *Tree, arena: Allocator, io: ?Io, out: *std.ArrayList(Row), dir: *Node, dir_path: []const u8, depth: usize) Allocator.Error!void {
    for (dir.children) |*n| {
        const p = try join(arena, dir_path, n.name);
        try out.append(arena, .{ .node = n, .depth = depth, .path = p });
        if (!n.is_dir or !n.open) continue;
        if (io) |i| try self.load(i, n, p);
        try self.collect(arena, io, out, n, p, depth + 1);
    }
}

/// Reads the entries of the folder `n` at `dir_path` unless they have been.
fn load(self: *Tree, io: Io, n: *Node, dir_path: []const u8) Allocator.Error!void {
    if (n.loaded) return;
    n.loaded = true;
    n.children = try self.read(io, dir_path, &n.failed);
}

/// The entries of the folder at `dir_path`, sorted; none when it cannot
/// be read, which sets `failed`.
fn read(self: *Tree, io: Io, dir_path: []const u8, failed: *bool) Allocator.Error![]Node {
    const a = self.arena.allocator();
    var list: std.ArrayList(Node) = .empty;
    failed.* = false;
    var d = Io.Dir.cwd().openDir(io, if (dir_path.len == 0) "." else dir_path, .{ .iterate = true }) catch {
        failed.* = true;
        return &.{};
    };
    defer d.close(io);
    var it = d.iterate();
    while (it.next(io) catch null) |e| {
        const is_dir = e.kind == .directory;
        if (!is_dir and e.kind != .file and e.kind != .sym_link) continue;
        if (e.name.len != 0 and e.name[0] == '.') continue;
        try list.append(a, .{ .name = try a.dupe(u8, e.name), .is_dir = is_dir });
    }
    std.mem.sort(Node, list.items, {}, lessThan);
    return list.items;
}

fn lessThan(_: void, a: Node, b: Node) bool {
    if (a.is_dir != b.is_dir) return a.is_dir;
    return std.ascii.lessThanIgnoreCase(a.name, b.name);
}

/// Reads every folder read so far again, into a new arena, keeping the
/// folders open that still exist; the rows of `rows` are stale after it.
pub fn reload(self: *Tree, io: Io) Allocator.Error!void {
    var fresh: Tree = try .init(self.arena.child_allocator, self.root_path);
    errdefer fresh.deinit();
    try fresh.reloadFrom(io, &fresh.root, &self.root, fresh.root_path);
    self.arena.deinit();
    self.* = fresh;
}

fn reloadFrom(self: *Tree, io: Io, n: *Node, old: *const Node, dir_path: []const u8) Allocator.Error!void {
    if (!old.loaded) return;
    try self.load(io, n, dir_path);
    for (n.children) |*c| {
        if (!c.is_dir) continue;
        const was = for (old.children) |*o| {
            if (o.is_dir and std.mem.eql(u8, o.name, c.name)) break o;
        } else continue;
        c.open = was.open;
        try self.reloadFrom(io, c, was, try join(self.arena.allocator(), dir_path, c.name));
    }
}
