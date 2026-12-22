//! The entry points a launch stops at: those the message names, those
//! named for the process ID, the user's, then `main` and its kin, the
//! image's own, and the C runtime's. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_ctrl_thread__run`, "on launches,
//! detect entry points, place traps") at d33d0a49 (MIT; Epic Games
//! Tools), without the entry points a module bakes in for that debugger.
// cspell:ignore voff vaddr dbgi wmain

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const rdi = rstd.rdi;
const artifact = rstd.artifact;
const Handle = types.Handle;

const hi_entry_points = [_][]const u8{ "WinMain", "wWinMain", "main", "wmain" };
const lo_entry_points = [_][]const u8{ "WinMainCRTStartup", "wWinMainCRTStartup", "mainCRTStartup", "wmainCRTStartup" };

/// The traps of the first entry points found in the process's first
/// module, appended to `out`; none where none is found.
pub fn appendTraps(c: *Ctrl, arena: Allocator, m: *const types.Msg, process: Handle, out: *std.ArrayList(demon.Trap)) Allocator.Error!void {
    const p = c.store.fromHandle(process) orelse return;
    const module = p.childFromKind(.module) orelse return;
    const base = module.vaddr_range.min;
    var access: artifact.Access = .init(c.gpa);
    defer access.close(c.io);
    const key = try c.dbgiKeyFromModule(module);
    const parsed: ?*const rdi.Parsed = if (key.isZero()) null else try c.di.rdiFromKey(&access, key, true, c.di.nowUs() + c.opts.debug_info_wait_us);

    var found = false;
    if (parsed) |r| {
        for (m.entry_points) |name| found = try push(arena, r, process, base, name, out) or found;
        if (!found) {
            var it = c.store.root.first;
            while (it) |e| : (it = e.next) {
                if (e.kind == .entry_point and e.os_id == p.os_id) found = try push(arena, r, process, base, e.string, out) or found;
            }
        }
        if (!found) {
            // the reference stops at the first of these that resolves, and
            // still looks on
            for (c.user_entry_points) |name| {
                if (try push(arena, r, process, base, name, out)) break;
            }
        }
        if (!found) {
            for (hi_entry_points) |name| found = try push(arena, r, process, base, name, out) or found;
        }
    }
    if (!found) {
        const voff = c.modules.entryPointVoff(module.handle);
        if (voff != 0) try out.append(arena, .{ .process = process, .vaddr = base + voff });
    }
    if (!found) {
        if (parsed) |r| {
            for (lo_entry_points) |name| found = try push(arena, r, process, base, name, out) or found;
        }
    }
}

/// A trap at the first address of the procedure `name`, if it has one.
fn push(arena: Allocator, r: *const rdi.Parsed, process: Handle, base: u64, name: []const u8, out: *std.ArrayList(demon.Trap)) Allocator.Error!bool {
    if (name.len == 0) return false;
    const voff = r.firstVoffFromProcedure(r.procedureFromName(name));
    if (voff == 0) return false;
    try out.append(arena, .{ .process = process, .vaddr = base + voff });
    return true;
}
