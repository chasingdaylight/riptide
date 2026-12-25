//! The commands on file path maps (#731): `add_file_path_map`, which adds an
//! empty one, named in the File Path Maps view, and `map_source_folder`,
//! which makes one of a breakpoint's file and a file of the debug info that
//! has its name in another folder. Both go in the user's file, where the
//! RAD Debugger puts them, since a folder is where it is on one machine;
//! the project's file may have maps too, listed after them. After
//! `RD_CmdKind_AddFilePathMap` and `RD_CmdKind_SetFileReplacementPath`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The reference makes the second from
//! a source file it does not find; the breakpoints' are RIPTIDE's.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const Engine = @import("Engine.zig");
const Frame = @import("../Frame.zig");
const margins = @import("margins.zig");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;
const debugging = project_mod.debugging;
const path_maps = project_mod.path_maps;
const samePath = project_mod.CompileCommands.samePath;
const artifact = rstd.artifact;
const basename = std.Io.Dir.path.basename;

pub const Kind = enum { add_file_path_map, map_source_folder };

pub const specs = [_]Spec{
    .{ .name = "add_file_path_map", .display_name = "Add File Path Map", .icon = .file_outline, .description = "Adds a new file path map.", .search_tags = "source,folder,remap" },
    .{ .name = "map_source_folder", .display_name = "Map Source Folder", .icon = .file_outline, .description = "Maps the folder the program was built in to the one a breakpoint's file is in, where the program has a file of its name but not the file.", .search_tags = "file,path,remap,breakpoint" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The lister's tag for the files offered, of the breakpoint
/// `UserPathMaps.listed` or of all.
pub const folders_tag = "source_folders";

pub fn status(fr: *const Frame, kind: Kind) Status {
    if (kind == .add_file_path_map) return .{ .enabled = true };
    const p = if (fr.projects.current) |*p| p else return .{ .enabled = false };
    return .{ .enabled = for (p.settings.debugging.breakpoints.items) |*b| {
        if (offered(b).len != 0) break true;
    } else false };
}

/// The files of the debug info `b`'s may be: those of its name, where the
/// last run found no code for it.
pub fn offered(b: *const debugging.Breakpoint) []const []const u8 {
    return if (b.enabled and b.bound == .no) b.elsewhere.files else &.{};
}

/// The maps that hold: the user's, then the project's, in `arena`.
pub fn all(fr: *const Frame, arena: Allocator) Allocator.Error![]const path_maps.PathMap {
    const project = if (fr.projects.current) |*p| p.settings.debugging.path_maps.items else &.{};
    return std.mem.concat(arena, path_maps.PathMap, &.{ fr.user_path_maps.list.items, project });
}

/// Runs `kind`: Map Source Folder on `regs.string`, a breakpoint's number,
/// `|` and the file of the debug info, or lists those of the breakpoint
/// numbered, or of all.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    if (kind == .add_file_path_map) {
        if (!try fr.rereadUserFile()) return changedOutside(fr);
        try fr.user_path_maps.add(.{});
        try store(fr, arena, "File path map added: give its folders in the File Path Maps view");
        return;
    }
    const at = std.mem.findScalar(u8, regs.string, '|') orelse {
        fr.user_path_maps.listed = std.fmt.parseInt(usize, regs.string, 10) catch 0;
        fr.lister.openItems(folders_tag, regs.ui_key);
        fr.panel_frame.menu_bar.leave();
        return;
    };
    const p = if (fr.projects.current) |*p| p else return;
    const n = std.fmt.parseInt(usize, regs.string[0..at], 10) catch return;
    const bps = p.settings.debugging.breakpoints.items;
    if (n == 0 or n > bps.len) return;
    const m = path_maps.between(regs.string[at + 1 ..], try hereOf(fr, arena, p.root, bps[n - 1].file));
    _ = try fr.rereadUserFile();
    try fr.user_path_maps.put(m);
    for (bps) |*b| b.elsewhere = .{};
    try store(fr, arena, try arena.print("{s} is {s} here", .{ m.source, m.dest }));
}

/// The file `file` of a breakpoint, absolute, in `arena`.
fn hereOf(fr: *Frame, arena: Allocator, root: []const u8, file: []const u8) Allocator.Error![]const u8 {
    const full = try debugging.absolute(arena, root, file);
    return if (fr.io) |io| fr.projects.absolute(arena, io, full) else full;
}

/// The lister's rows for `folders_tag`: each file of the debug info
/// offered, choosing it mapping its folder; one row for each map. A row is
/// named from the folder that differs, as whole paths begin alike.
pub fn items(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const only = fr.user_path_maps.listed;
    const p = if (fr.projects.current) |*p| p else return &.{};
    var out: std.ArrayList(Item) = .empty;
    for (p.settings.debugging.breakpoints.items, 1..) |*b, n| {
        if (only != 0 and n != only) continue;
        files: for (offered(b)) |f| {
            const m = path_maps.between(f, try hereOf(fr, arena, p.root, b.file));
            const detail = try arena.print("{s} is {s} here", .{ m.source, m.dest });
            for (out.items) |x| if (std.mem.eql(u8, x.detail, detail)) continue :files;
            try out.append(arena, .{ .name = f[m.source.len - basename(m.source).len ..], .detail = detail, .command = "map_source_folder", .string = try arena.print("{d}|{s}", .{ n, f }) });
        }
    }
    return out.items;
}

/// Map `i` of `all` given `text` for its member `name`.
pub fn setField(fr: *Frame, i: usize, name: []const u8, text: []const u8, arena: Allocator) Allocator.Error!void {
    const n = fr.user_path_maps.list.items.len;
    if (i < n) {
        if (!try fr.rereadUserFile()) return changedOutside(fr);
        if (try fr.user_path_maps.setField(i, name, text)) try store(fr, arena, null);
        return;
    }
    const p = if (fr.projects.current) |*p| p else return;
    try kept(fr, p.setEntryField(fr.io orelse return, .path_map, i - n, name, text));
}

/// Map `i` of `all` taken out.
pub fn remove(fr: *Frame, i: usize, arena: Allocator) Allocator.Error!void {
    const n = fr.user_path_maps.list.items.len;
    if (i < n) {
        if (!try fr.rereadUserFile()) return changedOutside(fr);
        fr.user_path_maps.remove(i);
        return store(fr, arena, null);
    }
    const p = if (fr.projects.current) |*p| p else return;
    try kept(fr, p.removeEntry(fr.io orelse return, .path_map, i - n));
}

fn kept(fr: *Frame, saved: project_mod.Project.SaveError!void) Allocator.Error!void {
    saved catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
}

/// Writes the user's file, and says `said` where that is done.
fn store(fr: *Frame, arena: Allocator, said: ?[]const u8) Allocator.Error!void {
    if (try fr.saveUserFile(arena)) if (said) |s| fr.setStatus(s);
    fr.debugger.tables.evaluator.invalidate();
}

/// The maps shown were others than the file has now: they are read, and
/// nothing is changed by a number that may be another's.
fn changedOutside(fr: *Frame) void {
    fr.debugger.tables.evaluator.invalidate();
    fr.setStatus("Your settings file was changed and is read again: try once more");
}

/// Looks for the files of the breakpoints the programs have no code for,
/// once for each debug info that loads or goes; those found stay after the
/// programs end.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const e = if (fr.debugger.engine) |*e| e else return;
    const p = if (fr.projects.current) |*p| p else return;
    const gen = e.di.loadGen();
    var maps: ?[]const path_maps.PathMap = null;
    for (p.settings.debugging.breakpoints.items) |*b| {
        if (b.file.len == 0 or b.elsewhere.gen == gen or !margins.unbound(&fr.debugger, b)) continue;
        const m = maps orelse blk: {
            const m = try all(fr, arena);
            maps = m;
            break :blk m;
        };
        const here = try hereOf(fr, arena, p.root, b.file);
        const found = try sameName(e, arena, try path_maps.sources(arena, m, here)) orelse {
            b.elsewhere = .{ .gen = gen };
            continue;
        };
        // those of a debug info that went stay, as the program may be ending
        if (found.len == 0 and b.elsewhere.files.len != 0) {
            b.elsewhere.gen = gen;
            continue;
        }
        const a = p.settings.debugging.arena.allocator();
        const own = try a.alloc([]const u8, found.len);
        for (own, found) |*o, f| o.* = try a.dupe(u8, f);
        b.elsewhere = .{ .files = own, .gen = gen };
        fr.debugger.tables.evaluator.invalidate();
    }
}

/// The files with code in the debug info loaded that have the name of
/// `paths[0]`, in other folders; null where it has one of `paths`. Those
/// with a relative path are left out, as they name no folder to map.
fn sameName(e: *Engine, arena: Allocator, paths: []const []const u8) Allocator.Error!?[]const []const u8 {
    var access: artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const name = basename(paths[0]);
    var out: std.ArrayList([]const u8) = .empty;
    for (try e.di.allLoadedKeys(arena)) |key| {
        const r = try e.di.rdiFromKey(&access, key, false, 0) orelse continue;
        const files = r.table(.source_files);
        for (1..@max(1, files.len)) |i| {
            const f = files.get(i);
            const normal = r.normalPathFromSourceFile(f);
            if (!std.ascii.eqlIgnoreCase(basename(normal), name)) continue;
            for (paths) |x| if (samePath(x, normal)) return null;
            if (f.source_line_map_idx == 0 or !std.Io.Dir.path.isAbsolute(normal)) continue;
            const full = try rstd.rdi.local.pathFromPathNodeIdx(arena, r, f.file_path_node_idx);
            for (out.items) |o| {
                if (samePath(o, full)) break;
            } else try out.append(arena, full);
        }
    }
    return out.items;
}
