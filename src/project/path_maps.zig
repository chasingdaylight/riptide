//! File path maps (#698): a folder debug info names, `source`, which is
//! `dest` on this machine, as a program built elsewhere has. After
//! `d_possible_path_overrides_from_maps_path`
//! (`src/dbg_engine/dbg_engine_user.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const settings_text = @import("../ide/settings_text.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const basename = std.Io.Dir.path.basename;

/// `file_path_map` of the reference.
pub const PathMap = struct { source: []const u8 = "", dest: []const u8 = "" };

/// A map's name in the project's file and the user's.
pub const setting = "file_path_map";

/// The map the config text's node `n` has, in `a`.
pub fn read(a: Allocator, n: *const Node) Allocator.Error!PathMap {
    return .{ .source = try settings_text.value(a, n, "source") orelse "", .dest = try settings_text.value(a, n, "dest") orelse "" };
}

/// `m` as config text.
pub fn write(arena: Allocator, m: PathMap) Allocator.Error![]const u8 {
    const n = try Node.new(arena, null, setting);
    if (m.source.len != 0) _ = try Node.new(arena, try Node.new(arena, n, "source"), m.source);
    if (m.dest.len != 0) _ = try Node.new(arena, try Node.new(arena, n, "dest"), m.dest);
    return metadesk.text(arena, n);
}

/// `m`'s member `name` given `text`, kept in `a`; whether it has that one.
pub fn setField(a: Allocator, m: *PathMap, name: []const u8, text: []const u8) Allocator.Error!bool {
    const slot = if (std.mem.eql(u8, name, "source")) &m.source else if (std.mem.eql(u8, name, "dest")) &m.dest else return false;
    slot.* = try a.dupe(u8, text);
    return true;
}

pub fn eql(a: []const PathMap, b: []const PathMap) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!std.mem.eql(u8, x.source, y.source) or !std.mem.eql(u8, x.dest, y.dest)) return false;
    return true;
}

/// Whether two maps' folders are the same one.
pub fn sameFolder(a: []const u8, b: []const u8) bool {
    const x = trimmed(a);
    const y = trimmed(b);
    if (x.len != y.len) return false;
    for (x, y) |c, d| if (folded(c) != folded(d)) return false;
    return true;
}

/// The map that makes the file `source` the file `dest`: without the names
/// both end in, as `RD_CmdKind_SetFileReplacementPath`
/// (`src/raddbg/raddbg_core.c`) finds it. `D:/ci/app/src/a.c` and
/// `C:/me/app/src/a.c` give `D:/ci` and `C:/me`.
pub fn between(source: []const u8, dest: []const u8) PathMap {
    var s = trimmed(source);
    var d = trimmed(dest);
    while (std.ascii.eqlIgnoreCase(basename(s), basename(d))) {
        const s_up = trimmed(s[0 .. s.len - basename(s).len]);
        const d_up = trimmed(d[0 .. d.len - basename(d).len]);
        if (s_up.len == 0 or d_up.len == 0 or s_up.len == s.len or d_up.len == d.len) break;
        s = s_up;
        d = d_up;
    }
    return .{ .source = s, .dest = d };
}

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
        if (eql(list, self.list)) return;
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
