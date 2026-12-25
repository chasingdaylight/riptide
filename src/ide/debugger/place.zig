//! Where a stopped thread, or one of its frames, is in the source: the file
//! and line of an address, through its module's debug info, read without
//! waiting; at an address where functions are inlined, the line in the one
//! asked for (`d_lines_from_dbgi_key_path_voff`,
//! `src/dbg_engine/dbg_engine_user.c`, as `rd_code_view_build` asks for a
//! thread's line, `src/raddbg/raddbg_views.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const path_maps = @import("../../project/path_maps.zig");
const Engine = @import("Engine.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Handle = debug.engine.Handle;

pub const Place = struct {
    /// The source file's path as the debug info names it, or where the
    /// project's file path maps have it (#698); empty where the
    /// address has no line.
    file: []const u8 = "",
    /// 1-based; 0 where the address has no line.
    line: u32 = 0,
    /// The function's name: the procedure's, or the inlined function's, or
    /// where the debug info has none the nearest export's (`name+0x1a3`).
    procedure: []const u8 = "",
    /// The module's file name.
    module: []const u8 = "",
};

pub const Lookup = union(enum) {
    found: Place,
    /// The module's debug info is not loaded yet; ask again.
    pending,
    /// No module, no debug info, or no line for the address.
    none,
};

/// The source line of `vaddr` in `process`, in the innermost function
/// inlined there that has one, copied to `arena`.
pub fn lookup(e: *Engine, arena: Allocator, process: Handle, vaddr: u64) Allocator.Error!Lookup {
    const l = try lookupIn(e, arena, process, vaddr, null);
    return switch (l) {
        .found => |p| if (p.line == 0) .none else l,
        else => l,
    };
}

/// The place of `vaddr` in `process` in the function `inner` counts from
/// the innermost inlined there (0), past them the one they are inlined
/// into; null for the innermost that has a line. A module without debug
/// info gives its name, and the nearest export's.
pub fn lookupIn(e: *Engine, arena: Allocator, process: Handle, vaddr: u64, inner: ?usize) Allocator.Error!Lookup {
    const mod = try moduleOf(e, arena, process, vaddr) orelse return .none;
    const voff = vaddr - mod.base;
    if (mod.key.isZero()) return .{ .found = .{ .module = mod.name, .procedure = try e.ctrl.modules.exportName(arena, mod.handle, voff) orelse "" } };
    var access: artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const r = try e.di.rdiFromKey(&access, mod.key, true, 0) orelse return .pending;
    const at = lineIn(r, voff, inner);
    const name = if (at.name.len != 0) try arena.dupe(u8, at.name) else try e.ctrl.modules.exportName(arena, mod.handle, voff) orelse "";
    var out: Place = .{ .module = mod.name, .procedure = name };
    if (at.line.line_num != 0) {
        const file = r.sourceFileFromLine(at.line);
        const named = try rdi.local.pathFromPathNodeIdx(arena, r, file.file_path_node_idx);
        const full = if (named.len != 0) named else try arena.dupe(u8, r.normalPathFromSourceFile(file));
        out.file = try path_maps.local(arena, e.maps.list, full);
        out.line = at.line.line_num;
    }
    return .{ .found = out };
}

pub const Module = struct {
    handle: Handle,
    /// Its file's name, in the arena.
    name: []const u8,
    base: u64,
    /// Its debug info's key; zero for none.
    key: debug.info.Key,
};

/// The module of `process` that `vaddr` is in.
pub fn moduleOf(e: *Engine, arena: Allocator, process: Handle, vaddr: u64) Allocator.Error!?Module {
    const store = e.ctrl.lockEntities();
    defer e.ctrl.unlockEntities();
    const p = store.fromHandle(process) orelse return null;
    const m = p.moduleFromVaddr(vaddr) orelse return null;
    const name = try arena.dupe(u8, std.Io.Dir.path.basename(m.string));
    return .{ .handle = m.handle, .name = name, .base = m.vaddr_range.min, .key = try e.ctrl.dbgiKeyFromModule(m) };
}

const At = struct { line: rdi.format.Line, name: []const u8 };

/// The line of `voff` and the function's name: in the line table of the
/// inlined function `inner` counts from the innermost, else (or for null,
/// past the innermost with a line) in its unit's and its procedure's.
fn lineIn(r: *const rdi.Parsed, voff: u64, inner: ?usize) At {
    var scope = r.scopeFromVoff(voff);
    // a scope's parents are before it, so the walk ends
    var depth: usize = 0;
    while (scope.inline_site_idx != 0 and depth < 256) : (depth += 1) {
        const site = r.inlineSiteFromScope(scope);
        if (inner == null or inner == depth) {
            const line: rdi.format.Line = if (site.line_table_idx == 0) .{} else r.lineFromLineTableVoff(r.element(.line_tables, site.line_table_idx), voff);
            if (inner != null or line.line_num != 0) return .{ .line = line, .name = r.stringFromIdx(site.name_string_idx) };
        }
        scope = r.parentFromScope(scope);
    }
    return .{ .line = r.lineFromVoff(voff), .name = r.nameFromProcedure(r.procedureFromVoff(voff)) };
}
