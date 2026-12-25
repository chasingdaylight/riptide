//! File path maps (#698): a folder debug info names, `source`, which is
//! `dest` on this machine, as a program built elsewhere has. After
//! `d_possible_path_overrides_from_maps_path`
//! (`src/dbg_engine/dbg_engine_user.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// `file_path_map` of the reference.
pub const PathMap = struct { source: []const u8 = "", dest: []const u8 = "" };

/// `file` and what debug info may name it: a path under a map's `dest`,
/// under its `source`.
pub fn sources(arena: Allocator, maps: []const PathMap, file: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.append(arena, file);
    for (maps) |m| if (try moved(arena, m.dest, m.source, file)) |p| try out.append(arena, p);
    return out.items;
}

/// Where the file debug info names `file` is here: by the first map whose
/// `source` it is under, else `file`.
pub fn local(arena: Allocator, maps: []const PathMap, file: []const u8) Allocator.Error![]const u8 {
    for (maps) |m| if (try moved(arena, m.source, m.dest, file)) |p| return p;
    return file;
}

/// `file`, which is `from` or under it, under `to`; null where it is not.
fn moved(arena: Allocator, from: []const u8, to: []const u8, file: []const u8) Allocator.Error!?[]const u8 {
    const f = trimmed(from);
    if (f.len == 0 or to.len == 0 or file.len < f.len) return null;
    for (f, file[0..f.len]) |x, y| if (folded(x) != folded(y)) return null;
    if (file.len > f.len and folded(file[f.len]) != '/') return null;
    return try std.mem.concat(arena, u8, &.{ trimmed(to), file[f.len..] });
}

fn trimmed(s: []const u8) []const u8 {
    return std.mem.trimEnd(u8, std.mem.trim(u8, s, " \t"), "/\\");
}

fn folded(c: u8) u8 {
    return if (c == '\\') '/' else std.ascii.toLower(c);
}

/// The maps kept where they are used, copied as they change.
pub const Kept = struct {
    arena: std.heap.ArenaAllocator,
    list: []const PathMap = &.{},

    pub fn deinit(self: *Kept) void {
        self.arena.deinit();
    }

    pub fn set(self: *Kept, list: []const PathMap) Allocator.Error!void {
        if (list.len == self.list.len) {
            for (list, self.list) |a, b| {
                if (!std.mem.eql(u8, a.source, b.source) or !std.mem.eql(u8, a.dest, b.dest)) break;
            } else return;
        }
        self.list = &.{};
        _ = self.arena.reset(.retain_capacity);
        const a = self.arena.allocator();
        const copy = try a.alloc(PathMap, list.len);
        for (copy, list) |*d, m| d.* = .{ .source = try a.dupe(u8, m.source), .dest = try a.dupe(u8, m.dest) };
        self.list = copy;
    }
};

test {
    _ = @import("_test/path_maps.zig");
}
