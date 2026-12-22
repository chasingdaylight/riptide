//! Every file of a project's folder and its folders, entries beginning
//! with a dot left out, as the Files view leaves them out; and the forms
//! among them, found by their files' names.

const std = @import("std");
const form_files = @import("../code/files.zig");
const Tree = @import("Tree.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// At most this many files are listed.
pub const max_files = 20000;

/// The paths of the files under `root`, each `root` joined with its path
/// in it, in `arena`, by folder and then by name; a folder that cannot be
/// read is passed over.
pub fn list(arena: Allocator, io: Io, root: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try walk(arena, io, root, &out);
    return out.items;
}

fn walk(arena: Allocator, io: Io, dir_path: []const u8, out: *std.ArrayList([]const u8)) Allocator.Error!void {
    var d = Io.Dir.cwd().openDir(io, if (dir_path.len == 0) "." else dir_path, .{ .iterate = true }) catch return;
    defer d.close(io);
    var names: std.ArrayList(Tree.Node) = .empty;
    var it = d.iterate();
    while (it.next(io) catch null) |e| {
        const is_dir = e.kind == .directory;
        if (!is_dir and e.kind != .file and e.kind != .sym_link) continue;
        if (e.name.len != 0 and e.name[0] == '.') continue;
        try names.append(arena, .{ .name = try arena.dupe(u8, e.name), .is_dir = is_dir });
    }
    std.mem.sort(Tree.Node, names.items, {}, byName);
    for (names.items) |n| {
        if (out.items.len >= max_files) return;
        const p = try Tree.join(arena, dir_path, n.name);
        if (n.is_dir) try walk(arena, io, p, out) else try out.append(arena, p);
    }
}

fn byName(_: void, a: Tree.Node, b: Tree.Node) bool {
    return std.ascii.lessThanIgnoreCase(a.name, b.name);
}

/// The forms of `paths`: each form's file the designer opens it by, a C
/// form's header only when its source is not there.
pub fn forms(arena: Allocator, paths: []const []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (paths) |p| {
        if (!form_files.isFormFile(p)) continue;
        if (std.mem.endsWith(u8, p, ".form.h")) {
            const source = try std.mem.concat(arena, u8, &.{ p[0 .. p.len - 1], "c" });
            if (contains(paths, source)) continue;
        }
        try out.append(arena, p);
    }
    return out.items;
}

fn contains(paths: []const []const u8, p: []const u8) bool {
    for (paths) |q| if (std.mem.eql(u8, q, p)) return true;
    return false;
}
