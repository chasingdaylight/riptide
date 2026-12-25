//! The user's own file path maps (#731), `file_path_map` in the user's
//! file, as the project's file has them: a folder that is another on each
//! machine is not the project's to say.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const project_mod = @import("../../project/__root__.zig");

const Allocator = std.mem.Allocator;
const path_maps = project_mod.path_maps;
const PathMap = path_maps.PathMap;

const UserPathMaps = @This();

/// The text the maps' paths are in, freed with the maps alone.
arena: std.heap.ArenaAllocator,
list: std.ArrayList(PathMap) = .empty,
/// The breakpoint whose files Map Source Folder lists, by its number from
/// 1; 0 for those of all.
listed: usize = 0,

pub fn init(gpa: Allocator) UserPathMaps {
    return .{ .arena = .init(gpa) };
}

pub fn deinit(self: *UserPathMaps) void {
    self.arena.deinit();
}

/// The maps of the user's file's `text`, in place of those before; whether
/// they are the same.
pub fn read(self: *UserPathMaps, text: []const u8) Allocator.Error!bool {
    var fresh: UserPathMaps = .init(self.arena.child_allocator);
    errdefer fresh.deinit();
    const a = fresh.arena.allocator();
    const parsed = try metadesk.parseText(a, "", text);
    var it = parsed.root.first;
    while (it) |n| : (it = n.next) if (std.mem.eql(u8, n.string, path_maps.setting)) try fresh.list.append(a, try path_maps.read(a, n));
    const same = path_maps.eql(fresh.list.items, self.list.items);
    fresh.listed = self.listed;
    self.deinit();
    self.* = fresh;
    return same;
}

/// The maps as config text, in `gpa`; empty for none.
pub fn write(self: *const UserPathMaps, gpa: Allocator) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts: std.ArrayList([]const u8) = .empty;
    for (self.list.items) |m| try parts.append(arena, try path_maps.write(arena, m));
    return std.mem.concat(gpa, u8, parts.items);
}

pub fn add(self: *UserPathMaps, m: PathMap) Allocator.Error!void {
    const a = self.arena.allocator();
    try self.list.append(a, .{ .source = try a.dupe(u8, m.source), .dest = try a.dupe(u8, m.dest) });
}

/// `m` in place of the map of its `source`, or added.
pub fn put(self: *UserPathMaps, m: PathMap) Allocator.Error!void {
    for (self.list.items) |*x| if (path_maps.sameFolder(x.source, m.source)) {
        x.dest = try self.arena.allocator().dupe(u8, m.dest);
        return;
    };
    try self.add(m);
}

/// Map `i`'s member `name` given `text`; whether there is such a one.
pub fn setField(self: *UserPathMaps, i: usize, name: []const u8, text: []const u8) Allocator.Error!bool {
    if (i >= self.list.items.len) return false;
    return path_maps.setField(self.arena.allocator(), &self.list.items[i], name, text);
}

pub fn remove(self: *UserPathMaps, i: usize) void {
    if (i < self.list.items.len) _ = self.list.orderedRemove(i);
}
