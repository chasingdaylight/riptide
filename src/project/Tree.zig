//! A project's folder as a tree: each folder read when it is first opened,
//! folders first, then files, by name; `.git` left out. An entry whose
//! name begins with a dot is hidden, and one a `.gitignore` of the
//! project names (the folder's or one above it, the nearest deciding, as
//! git reads them; rstd's `text.gitignore`) is ignored, as is all under an
//! ignored folder; both are shown or left out as asked. Rows can be
//! filtered by their names, every folder read for it but those hidden or
//! ignored. Read again on request, keeping which folders are open.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const fuzzy = rstd.rgl.drawlist.fuzzy;
const gitignore = rstd.text.gitignore;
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
    /// Its name begins with a dot.
    hidden: bool = false,
    /// A `.gitignore` names it or a folder above it; as of the last `rows`.
    ignored: bool = false,
    /// A folder's own `.gitignore`, once read.
    ignore: gitignore.Ignore = .{},
};

/// A node shown: its depth below the root's entries, its path, and
/// whether its entries are shown after it.
pub const Row = struct { node: *Node, depth: usize, path: []const u8, expanded: bool = false };

/// What `rows` shows.
pub const Options = struct {
    /// The hidden and ignored entries, too.
    show_ignored: bool = true,
    /// The files whose names match it (`fuzzy.find`) and the folders on
    /// their way, open; all rows when empty.
    filter: []const u8 = "",
};

/// The `.gitignore` of a folder above the entries, and where the paths
/// below it begin in their path from the root.
const Scope = struct { ignore: gitignore.Ignore, start: usize };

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
pub fn rows(self: *Tree, arena: Allocator, io: ?Io, options: Options) Allocator.Error![]const Row {
    var out: std.ArrayList(Row) = .empty;
    if (io) |i| if (self.stale) try self.reload(i);
    if (io) |i| try self.load(i, &self.root, self.root_path);
    var scopes: std.ArrayList(Scope) = .empty;
    const walk: Walk = .{ .tree = self, .arena = arena, .io = io, .out = &out, .scopes = &scopes, .options = options };
    _ = try walk.folder(&self.root, self.root_path, "", 0, false);
    return out.items;
}

/// A folder read: its name, and how many folders below the root it is in.
pub const Folder = struct { name: []const u8 = "", depth: usize = 0, open: bool = false };

/// The folders read below the root, each before those in it, in `arena`;
/// the names are the tree's own.
pub fn folders(self: *const Tree, arena: Allocator) Allocator.Error![]const Folder {
    var out: std.ArrayList(Folder) = .empty;
    try listFolders(arena, &self.root, 0, &out);
    return out.items;
}

fn listFolders(arena: Allocator, n: *const Node, depth: usize, out: *std.ArrayList(Folder)) Allocator.Error!void {
    for (n.children) |*c| {
        if (!c.is_dir or !c.loaded) continue;
        try out.append(arena, .{ .name = c.name, .depth = depth, .open = c.open });
        try listFolders(arena, c, depth + 1, out);
    }
}

/// Has the folders of `list` (`folders`) open as they were once the tree,
/// which is unread, is read at the next `rows`; those that are gone are
/// passed over.
pub fn restore(self: *Tree, list: []const Folder) Allocator.Error!void {
    if (list.len == 0) return;
    var i: usize = 0;
    self.root.children = try self.unread(list, &i, 0);
    self.root.loaded = true;
    self.stale = true;
}

/// The folders of `list` from `i` on that are in one at `depth`, as nodes
/// for `reload` to look for.
fn unread(self: *Tree, list: []const Folder, i: *usize, depth: usize) Allocator.Error![]Node {
    const a = self.arena.allocator();
    var out: std.ArrayList(Node) = .empty;
    while (i.* < list.len and list[i.*].depth >= depth) {
        const f = list[i.*];
        i.* += 1;
        const children = try self.unread(list, i, depth + 1);
        try out.append(a, .{ .name = try a.dupe(u8, f.name), .is_dir = true, .open = f.open, .loaded = true, .children = children });
    }
    return out.items;
}

const Walk = struct {
    tree: *Tree,
    arena: Allocator,
    io: ?Io,
    out: *std.ArrayList(Row),
    scopes: *std.ArrayList(Scope),
    options: Options,

    /// Appends the rows of the entries of `dir`, at `dir_path`, `rel` from
    /// the root with `/` between names; whether any matched the filter.
    fn folder(w: Walk, dir: *Node, dir_path: []const u8, rel: []const u8, depth: usize, ignored: bool) Allocator.Error!bool {
        const scoped = dir.ignore.rules.len != 0;
        if (scoped) try w.scopes.append(w.arena, .{ .ignore = dir.ignore, .start = if (rel.len == 0) 0 else rel.len + 1 });
        defer if (scoped) {
            _ = w.scopes.pop();
        };
        const filtering = w.options.filter.len != 0;
        var any = false;
        for (dir.children) |*n| {
            const r = if (rel.len == 0) n.name else try std.mem.concat(w.arena, u8, &.{ rel, "/", n.name });
            n.ignored = ignored or w.ignores(r, n.is_dir);
            const out_of_sight = n.hidden or n.ignored;
            if (out_of_sight and !w.options.show_ignored) continue;
            const p = try join(w.arena, dir_path, n.name);
            const at = w.out.items.len;
            const descend = n.is_dir and if (filtering) !out_of_sight else n.open;
            try w.out.append(w.arena, .{ .node = n, .depth = depth, .path = p, .expanded = descend });
            var matched = !filtering or (try fuzzy.find(w.arena, w.options.filter, n.name)).all();
            if (descend) {
                if (w.io) |i| try w.tree.load(i, n, p);
                if (try w.folder(n, p, r, depth + 1, n.ignored)) matched = true;
            }
            if (matched) any = true else w.out.shrinkRetainingCapacity(at);
        }
        return any;
    }

    /// Whether the nearest `.gitignore` that speaks of `rel` ignores it.
    fn ignores(w: Walk, rel: []const u8, is_dir: bool) bool {
        var i = w.scopes.items.len;
        while (i > 0) {
            i -= 1;
            const s = w.scopes.items[i];
            if (s.ignore.match(rel[s.start..], is_dir)) |v| return v;
        }
        return false;
    }
};

/// Reads the entries of the folder `n` at `dir_path` unless they have
/// been, and its `.gitignore`.
fn load(self: *Tree, io: Io, n: *Node, dir_path: []const u8) Allocator.Error!void {
    if (n.loaded) return;
    n.loaded = true;
    n.children = try self.read(io, dir_path, &n.failed);
    for (n.children) |c| if (!c.is_dir and std.mem.eql(u8, c.name, ".gitignore")) {
        const a = self.arena.allocator();
        const file = try join(a, if (dir_path.len == 0) "." else dir_path, c.name);
        const text = Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1 << 20)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => break,
        };
        n.ignore = try .parse(a, text);
    };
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
        if (std.mem.eql(u8, e.name, ".git")) continue;
        try list.append(a, .{ .name = try a.dupe(u8, e.name), .is_dir = is_dir, .hidden = e.name.len != 0 and e.name[0] == '.' });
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
