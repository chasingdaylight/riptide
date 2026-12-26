//! User breakpoints resolved into the demon's traps: a file and line
//! through a module's line tables, a procedure's name through its name
//! map, an address as it is, and any other expression through the
//! evaluator. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` ("Breakpoint Resolution") at d33d0a49
//! (MIT; Epic Games Tools). A procedure's name is looked up in each
//! module on its own, before the evaluator, whose names stop at the first
//! module that has one. Conditions are `hits.zig`'s.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const entities = @import("entities.zig");
const paths = @import("paths.zig");
const eval_scope = @import("eval_scope.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const rdi = rstd.rdi;
const artifact = rstd.artifact;
const Breakpoint = types.Breakpoint;
const Handle = types.Handle;
const Entity = entities.Entity;

/// The trap ID of a user breakpoint: its index in the message's list,
/// plus one so that no user trap has ID 0.
pub fn userTrapId(idx: usize) u64 {
    return @as(u64, idx) + 1;
}

/// Set on the ID of a trap from a breakpoint the program asked for.
pub const program_bp_bit: u64 = 1 << 63;

/// The user breakpoint of a trap ID, if it is one.
pub fn userBpFromTrapId(bps: []const Breakpoint, id: u64) ?*const Breakpoint {
    if (id == 0 or id & program_bp_bit != 0 or id > bps.len) return null;
    return &bps[@intCast(id - 1)];
}

/// `d_ctrl_thread__eval_scope_begin`'s wait: the module's RDI, waited for
/// up to the engine's limit where there are breakpoints to resolve.
pub fn rdiForModule(c: *Ctrl, access: *artifact.Access, module: *const Entity, bps: []const Breakpoint) Allocator.Error!?*const rdi.Parsed {
    if (bps.len == 0) return null;
    const key = try c.dbgiKeyFromModule(module);
    if (key.isZero()) return null;
    return c.di.rdiFromKey(access, key, true, c.di.nowUs() + c.opts.debug_info_wait_us);
}

/// `d_ctrl_thread__append_resolved_module_user_bp_traps`; an expression
/// is evaluated in `thread`, or without one, and resolves in the module its
/// address is in.
pub fn appendModuleTraps(c: *Ctrl, arena: Allocator, access: *artifact.Access, process: Handle, thread: Handle, module: *const Entity, bps: []const Breakpoint, out: *std.ArrayList(demon.Trap)) Allocator.Error!void {
    const base = module.vaddr_range.min;
    const p = try rdiForModule(c, access, module, bps) orelse {
        // only an exported name is known of it
        for (bps, 0..) |bp, idx| {
            if (bp.file_path.len != 0 or bp.vaddr_expr.len == 0 or bp.module.len != 0) continue;
            const voff = c.modules.exportVoff(module.handle, bp.vaddr_expr) orelse continue;
            try out.append(arena, addressTrap(process, voff + base, idx, bp));
        }
        return;
    };
    var exprs: Exprs = .{ .c = c, .arena = arena, .process = process, .thread = thread, .bps = bps };
    defer exprs.end();
    for (bps, 0..) |bp, idx| {
        if (bp.module.len != 0) continue;
        if (bp.file_path.len != 0) {
            const voffs = try lineVoffs(arena, p, module, bp.file_path, bp.line);
            for (0..@intCast(voffs.len)) |i| {
                try out.append(arena, .{ .process = process, .vaddr = voffs.get(i) + base, .id = userTrapId(idx) });
            }
        } else if (bp.vaddr_expr.len != 0 and parseNumber(bp.vaddr_expr) == null) {
            // a procedure's name, looked up in this module
            const proc = p.procedureFromName(bp.vaddr_expr);
            const named = p.firstVoffFromProcedure(proc);
            const voff = if (named != 0) named else c.modules.exportVoff(module.handle, bp.vaddr_expr) orelse 0;
            const vaddr = if (voff != 0) voff + base else try exprs.address(bp.vaddr_expr) orelse continue;
            if (vaddr < base or module.vaddr_range.max <= vaddr) continue;
            try out.append(arena, addressTrap(process, vaddr, idx, bp));
        }
    }
}

fn addressTrap(process: Handle, vaddr: u64, idx: usize, bp: Breakpoint) demon.Trap {
    return .{
        .process = process,
        .vaddr = vaddr,
        .id = userTrapId(idx),
        .flags = bp.flags.trapFlags(),
        // where one runs, it is its first byte
        .size = if (bp.flags.trapFlags() == demon.TrapFlags.break_on_execute) 1 else @intCast(@min(bp.size, std.math.maxInt(u32))),
    };
}

/// The addresses of expressions, in a scope made for the first.
const Exprs = struct {
    c: *Ctrl,
    arena: Allocator,
    process: Handle,
    thread: Handle,
    bps: []const Breakpoint,
    scope: ?*eval_scope.Scope = null,

    /// Null where `text` names no address now.
    fn address(x: *Exprs, text: []const u8) Allocator.Error!?u64 {
        const s = x.scope orelse blk: {
            const s = try x.arena.create(eval_scope.Scope);
            try s.begin(x.arena, x.c, x.process, x.thread, x.bps);
            x.scope = s;
            break :blk s;
        };
        const vaddr = try s.address(text) orelse return null;
        return if (vaddr != 0) vaddr else null;
    }

    fn end(x: *Exprs) void {
        if (x.scope) |s| s.end();
    }
};

/// The source file of `module`'s debug info `p` that `file_path` names:
/// as it is, or relative to the debug info's folder or the module's; 0
/// where none is.
pub fn sourceFileIdx(arena: Allocator, p: *const rdi.Parsed, module: *const Entity, file_path: []const u8) Allocator.Error!u32 {
    const dbgi_path = if (module.childFromKind(.debug_info_path)) |e| e.string else "";
    const normal = try paths.lowerSlashes(arena, file_path);
    const candidates = [_][]const u8{
        normal,
        try paths.relativeFrom(arena, normal, paths.folder(dbgi_path)),
        try paths.relativeFrom(arena, normal, paths.folder(module.string)),
    };
    for (candidates) |cand| {
        const src_id = p.sourceFileIdxFromNormalPath(cand);
        if (src_id != 0) return src_id;
    }
    return 0;
}

/// The first address of line `line` of `file_path` (or of the next line
/// with code) in a module of `process` whose debug info is loaded; null
/// where none has it. For `set_next_statement`, from any thread.
pub fn vaddrFromFileLine(c: *Ctrl, arena: Allocator, process: Handle, file_path: []const u8, line: u32) Allocator.Error!?u64 {
    var access: artifact.Access = .init(c.gpa);
    defer access.close(c.io);
    const store = c.lockEntities();
    defer c.unlockEntities();
    const p = store.fromHandle(process) orelse return null;
    var it = p.first;
    while (it) |m| : (it = m.next) {
        if (m.kind != .module) continue;
        const key = try c.dbgiKeyFromModule(m);
        if (key.isZero()) continue;
        const r = try c.di.rdiFromKey(&access, key, true, 0) orelse continue;
        const voffs = try lineVoffs(arena, r, m, file_path, line);
        if (voffs.len != 0) return m.vaddr_range.min + voffs.get(0);
    }
    return null;
}

/// The addresses of line `line` of `file_path` (or of the next line with
/// code) in the module of `process` at `vaddr`, whose debug info is
/// loaded; none where it is not. For the Disassembly view's margin.
pub fn lineAddresses(c: *Ctrl, arena: Allocator, process: Handle, vaddr: u64, file_path: []const u8, line: u32) Allocator.Error![]const u64 {
    var access: artifact.Access = .init(c.gpa);
    defer access.close(c.io);
    const store = c.lockEntities();
    defer c.unlockEntities();
    const p = store.fromHandle(process) orelse return &.{};
    const m = p.moduleFromVaddr(vaddr) orelse return &.{};
    const key = try c.dbgiKeyFromModule(m);
    if (key.isZero()) return &.{};
    const r = try c.di.rdiFromKey(&access, key, true, 0) orelse return &.{};
    const voffs = try lineVoffs(arena, r, m, file_path, line);
    const out = try arena.alloc(u64, @intCast(voffs.len));
    for (out, 0..) |*o, i| o.* = m.vaddr_range.min + voffs.get(i);
    return out;
}

/// The offsets of line `line` of `file_path` in `module`, whose debug
/// info is `p`, or of the next line with code; none where it has no such
/// file.
fn lineVoffs(arena: Allocator, p: *const rdi.Parsed, module: *const Entity, file_path: []const u8, line: u32) Allocator.Error!rdi.View(u64) {
    const src_id = try sourceFileIdx(arena, p, module, file_path);
    if (src_id == 0) return .{};
    const map = p.sourceLineMap(p.sourceLineMapFromSourceFile(p.element(.source_files, src_id)));
    return rdi.lines.lineVoffsFromNum(map, line);
}

/// `d_ctrl_thread__append_resolved_process_user_bp_traps`: breakpoints
/// on addresses, and on expressions whose address is in no module.
pub fn appendProcessTraps(c: *Ctrl, arena: Allocator, process: *const Entity, thread: Handle, bps: []const Breakpoint, out: *std.ArrayList(demon.Trap)) Allocator.Error!void {
    var exprs: Exprs = .{ .c = c, .arena = arena, .process = process.handle, .thread = thread, .bps = bps };
    defer exprs.end();
    for (bps, 0..) |bp, idx| {
        if (bp.file_path.len != 0 or bp.vaddr_expr.len == 0 or bp.module.len != 0) continue;
        const vaddr = parseNumber(bp.vaddr_expr) orelse blk: {
            const at = try exprs.address(bp.vaddr_expr) orelse continue;
            if (process.moduleFromVaddr(at) != null) continue;
            break :blk at;
        };
        if (vaddr != 0) try out.append(arena, addressTrap(process.handle, vaddr, idx, bp));
    }
}

/// `d_ctrl_thread__append_program_defined_bp_traps`.
pub fn appendProgramTrap(arena: Allocator, bp: *const Entity, out: *std.ArrayList(demon.Trap)) Allocator.Error!void {
    const process = bp.parent orelse return;
    try out.append(arena, .{
        .process = process.handle,
        .vaddr = bp.vaddr_range.min,
        .id = @as(u64, bp.id) | program_bp_bit,
        .flags = bp.bp_flags.trapFlags(),
        .size = @intCast(@min(bp.vaddr_range.len(), std.math.maxInt(u32))),
    });
}

fn parseNumber(s: []const u8) ?u64 {
    return std.fmt.parseInt(u64, std.mem.trim(u8, s, " \t"), 0) catch null;
}
