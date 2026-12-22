//! Where a stopped thread is in the source: the file and line of its
//! instruction pointer, through its module's debug info, read without
//! waiting, the innermost of a function inlined there
//! (`d_lines_from_dbgi_key_path_voff`, `src/dbg_engine/dbg_engine_user.c`,
//! as `rd_code_view_build` asks for a thread's line,
//! `src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.
// cspell:ignore vaddr voff dbgi

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const Engine = @import("Engine.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Handle = debug.engine.Handle;

pub const Place = struct {
    /// The source file's path as the debug info names it.
    file: []const u8,
    /// 1-based.
    line: u32,
    /// The procedure's name, if the debug info has one.
    procedure: []const u8 = "",
};

pub const Lookup = union(enum) {
    found: Place,
    /// The module's debug info is not loaded yet; ask again.
    pending,
    /// No module, no debug info, or no line for the address.
    none,
};

/// The source line of `vaddr` in `process`, copied to `arena`.
pub fn lookup(e: *Engine, arena: Allocator, process: Handle, vaddr: u64) Allocator.Error!Lookup {
    const key, const base = blk: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        const p = store.fromHandle(process) orelse return .none;
        const module = p.moduleFromVaddr(vaddr) orelse return .none;
        const key = try e.ctrl.dbgiKeyFromModule(module);
        break :blk .{ key, module.vaddr_range.min };
    };
    if (key.isZero()) return .none;
    var access: artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const r = try e.di.rdiFromKey(&access, key, true, 0) orelse return .pending;
    const voff = vaddr - base;
    const line = innermostLine(r, voff);
    if (line.line_num == 0) return .none;
    const file = r.sourceFileFromLine(line);
    const named = try rdi.local.pathFromPathNodeIdx(arena, r, file.file_path_node_idx);
    const path = if (named.len != 0) named else try arena.dupe(u8, r.normalPathFromSourceFile(file));
    const name = r.nameFromProcedure(r.procedureFromVoff(voff));
    return .{ .found = .{ .file = path, .line = line.line_num, .procedure = try arena.dupe(u8, name) } };
}

/// The line of `voff` in the line table of the innermost function inlined
/// there that has one, else in its unit's.
fn innermostLine(r: *const rdi.Parsed, voff: u64) rdi.format.Line {
    var scope = r.scopeFromVoff(voff);
    // a scope's parents are before it, so the walk ends
    var depth: usize = 0;
    while (scope.inline_site_idx != 0 and depth < 256) : (depth += 1) {
        const site = r.inlineSiteFromScope(scope);
        if (site.line_table_idx != 0) {
            const line = r.lineFromLineTableVoff(r.element(.line_tables, site.line_table_idx), voff);
            if (line.line_num != 0) return line;
        }
        scope = r.parentFromScope(scope);
    }
    return r.lineFromVoff(voff);
}
