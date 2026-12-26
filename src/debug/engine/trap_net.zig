//! Trap nets: the traps a step sets around a thread's instruction, line or
//! scope, and what each does when hit. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_user.c` (`d_trap_net_from_thread__step_over_inst`,
//! `__step_over_line`, `__step_into_line`, `__step_out_scope`,
//! `__step_to_exit`) at d33d0a49 (MIT; Epic Games Tools). They read the
//! thread's registers, memory and call stack through the engine's caches,
//! from any thread.
const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");
const unwind = @import("unwind.zig");
const memory = @import("memory.zig");
const call_stack = @import("call_stack.zig");
const lines = @import("lines.zig");
const returned = @import("returned.zig");
const step_past = @import("step_past.zig");
const disasm = @import("../disasm/__root__.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Handle = types.Handle;
const Trap = types.Trap;
const TrapFlags = types.TrapFlags;
const TrapNet = types.TrapNet;
const Range = lines.Range;
const InstFlags = disasm.InstFlags;
const Module = unwind.Snapshot.Module;

/// The steps that are run with a trap net; `step_into_inst` has none and
/// is a single step.
pub const Kind = enum { step_into_inst, step_over_inst, step_into_line, step_over_line, step_out, step_to_exit };

/// The trap net of `kind` for `thread`, in `arena`; an empty net, its read
/// not good, where the thread is gone. A step into goes over the calls whose
/// functions `past` has.
pub fn fromThread(c: *Ctrl, arena: Allocator, kind: Kind, thread: Handle, past: []const step_past.StepPast) Allocator.Error!TrapNet {
    const snap = unwind.snapshot(c, arena, thread) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoThread => return .{},
    };
    const t: Thread = .{ .c = c, .arena = arena, .snap = snap, .ip = (try c.regBlock(thread)).rip };
    return switch (kind) {
        .step_into_inst => .{ .good_read = true },
        .step_over_inst => t.stepOverInst(),
        .step_into_line => t.stepLine(.into, past),
        .step_over_line => t.stepLine(.over, &.{}),
        .step_out => t.stepOut(false),
        .step_to_exit => t.stepOut(true),
    };
}

const Thread = struct {
    c: *Ctrl,
    arena: Allocator,
    snap: unwind.Snapshot,
    ip: u64,

    fn code(t: Thread, rng: Range, wait_for_fresh: bool, deadline_us: u64) Allocator.Error!memory.Slice {
        return memory.slice(t.c, t.arena, t.snap.process, rng.min, rng.max, wait_for_fresh, deadline_us);
    }

    /// `d_trap_net_from_thread__step_over_inst`.
    fn stepOverInst(t: Thread) Allocator.Error!TrapNet {
        var net: TrapNet = .{ .good_line_info = true };
        const s = try t.code(.{ .min = t.ip, .max = t.ip +| disasm.maxInstructionSize(t.snap.arch) }, true, t.c.cache.nowUs() + 10_000);
        if (s.data.len == 0 or s.any_byte_bad or s.stale) return net;
        net.good_read = true;
        const inst = try disasm.fromCode(t.arena, t.snap.arch, t.ip, s.data, .intel);
        // a call or a repeated instruction: run until it is done
        if (inst.flags.call or inst.flags.repeats) {
            net.traps = try t.arena.dupe(Trap, &.{.{ .flags = .{ .end_stepping = true }, .vaddr = t.ip + inst.size }});
        }
        return net;
    }

    /// `d_trap_net_from_thread__step_over_line` and `__step_into_line`.
    fn stepLine(t: Thread, how: enum { over, into }, past: []const step_past.StepPast) Allocator.Error!TrapNet {
        var access: artifact.Access = .init(t.c.gpa);
        defer access.close(t.c.io);
        const module = t.snap.moduleFromVaddr(t.ip);
        const r: ?*const rdi.Parsed = if (module) |m| (if (m.dbgi_key.isZero()) null else try t.c.di.rdiFromKey(&access, m.dbgi_key, true, 0)) else null;
        const base = if (module) |m| m.vaddr_range.min else 0;

        // the line's range, and every other range of the same line
        var line_rng: Range = .{};
        var same_line: []const Range = &.{};
        if (r) |p| if (lines.lineFromVoff(p, t.ip - base)) |l| {
            line_rng = lines.vaddrRange(l.voff_range, base);
            same_line = try lines.rangesOfLine(t.arena, p, l.file_idx, l.line_num, base);
        };
        // across ranges of the same line that follow on, in any order
        if (how == .over) {
            var changed = true;
            while (changed) {
                changed = false;
                for (same_line) |n| {
                    if (n.min <= line_rng.max and line_rng.max < n.max) {
                        line_rng.max = n.max;
                        changed = true;
                    }
                }
            }
        }
        // lines MSVC marks for Just My Code belong to the line before them
        if (r) |p| if (lines.lineFromVoff(p, line_rng.max -% base)) |l| {
            if (l.line_num == 0xf00f00 or l.line_num == 0xfeefee) line_rng.max = base + l.voff_range.max;
        };

        var net: TrapNet = .{ .good_line_info = line_rng.max != 0 };
        if (!net.good_line_info) return net;
        const s = try t.code(line_rng, true, t.c.cache.nowUs() + 10_000);
        if (s.data.len < line_rng.len() or s.any_byte_bad or s.stale) return net;
        net.good_read = true;

        const mask: InstFlags = .{ .call = true, .branch = true, .unconditional_jump = true, .changes_stack_pointer = true, .@"return" = true };
        const flow = try disasm.ctrl_flow.fromCode(t.arena, mask, false, t.snap.arch, line_rng.min, s.data);
        var last_call: ?usize = null;
        for (flow.exit_points, 0..) |p, i| if (p.inst_flags.call) {
            last_call = i;
        };

        var traps: std.ArrayList(Trap) = .empty;
        for (flow.exit_points, 0..) |point, i| {
            var flags: TrapFlags = .{};
            var add = true;
            var at = point.vaddr;
            const leaves = point.inst_flags.branch or point.inst_flags.unconditional_jump or point.inst_flags.@"return";
            // into: a call that is not the last, to code without lines, is passed over
            if (how == .into and point.inst_flags.call and last_call != i and point.jump_dest_vaddr != 0) {
                if (!try t.hasLine(&access, point.jump_dest_vaddr)) add = false;
            }
            // nor one to a function to go past, the last too
            if (how == .into and point.inst_flags.call and point.jump_dest_vaddr != 0 and try t.isPast(&access, point.jump_dest_vaddr, past)) add = false;
            if (leaves or (how == .into and point.inst_flags.call)) {
                flags.single_step_after_hit = true;
                flags.end_stepping = true;
                if (how == .into) flags.ignore_stack_pointer_check = true;
                // a jump that stays on the line sets nothing
                if (line_rng.contains(point.jump_dest_vaddr)) add = false;
                for (same_line) |n| {
                    if (n.contains(point.jump_dest_vaddr)) add = false;
                }
                // at the destination where it is known, with no single step
                if (point.jump_dest_vaddr != 0) {
                    at = point.jump_dest_vaddr;
                    flags.single_step_after_hit = false;
                }
            } else if (point.inst_flags.call) {
                // over: into the call, then the stack pointer to come back to
                flags.save_stack_pointer_before = true;
                flags.single_step_after_hit = true;
            } else if (point.inst_flags.changes_stack_pointer) {
                flags.single_step_after_hit = true;
                flags.save_stack_pointer_after = true;
            }
            if (add) try traps.append(t.arena, .{ .flags = flags, .vaddr = at });
        }

        // the ends of the line's ranges that no other of them starts at
        for (same_line, 0..) |n, i| {
            const in_line = for (same_line, 0..) |n2, j| {
                if (i != j and n.max == n2.min) break true;
            } else false;
            if (!in_line) try traps.append(t.arena, .{ .flags = .{ .end_stepping = true }, .vaddr = n.max });
        }
        net.traps = traps.items;
        return net;
    }

    fn isPast(t: Thread, access: *artifact.Access, vaddr: u64, past: []const step_past.StepPast) Allocator.Error!bool {
        const m = t.snap.moduleFromVaddr(vaddr) orelse return false;
        if (past.len == 0 or m.dbgi_key.isZero()) return false;
        const p = try t.c.di.rdiFromKey(access, m.dbgi_key, true, 0) orelse return false;
        return step_past.has(t.arena, p, vaddr - m.vaddr_range.min, past);
    }

    /// Whether `vaddr` has a line in its module's debug info.
    fn hasLine(t: Thread, access: *artifact.Access, vaddr: u64) Allocator.Error!bool {
        const m = t.snap.moduleFromVaddr(vaddr) orelse return false;
        if (m.dbgi_key.isZero()) return false;
        const p = try t.c.di.rdiFromKey(access, m.dbgi_key, true, 0) orelse return false;
        return lines.lineFromVoff(p, vaddr - m.vaddr_range.min) != null;
    }

    /// `d_trap_net_from_thread__step_out_scope`, and `__step_to_exit`
    /// where `to_exit`: traps where the scope's code leaves it (to exit,
    /// at the jumps that leave), and at the caller's return address.
    fn stepOut(t: Thread, to_exit: bool) Allocator.Error!TrapNet {
        const read_end = t.c.cache.nowUs() + 1_000_000;
        var access: artifact.Access = .init(t.c.gpa);
        defer access.close(t.c.io);
        const cs = try call_stack.fromThread(t.c, &access, t.snap.thread, true, true, read_end);
        const module = t.snap.moduleFromVaddr(t.ip);
        const base = if (module) |m| m.vaddr_range.min else 0;

        // the scope's ranges, and what its function returns
        var scope_ranges: std.ArrayList(Range) = .empty;
        var result: ?returned.Result = null;
        if (module) |m| if (!m.dbgi_key.isZero()) if (try t.c.di.rdiFromKey(&access, m.dbgi_key, true, 0)) |p| {
            result = returned.resultOf(p, t.snap.arch, t.ip - base);
            const scope = p.scopeFromVoff(t.ip - base);
            const voffs = p.table(.scope_voff_data);
            var idx: u64 = scope.voff_range_first;
            while (idx + 1 < scope.voff_range_opl and idx + 1 < voffs.len) : (idx += 1) {
                try scope_ranges.append(t.arena, .{ .min = voffs.get(idx), .max = voffs.get(idx + 1) });
            }
        };

        var net: TrapNet = .{ .good_read = true, .good_line_info = true };
        var traps: std.ArrayList(Trap) = .empty;
        const end: TrapFlags = .{ .end_stepping = true, .ignore_stack_pointer_check = true };
        const mask: InstFlags = .{ .branch = true, .unconditional_jump = true, .@"return" = true };
        for (scope_ranges.items) |voff_rng| {
            const vaddr_rng = lines.vaddrRange(voff_rng, base);
            const s = try t.code(vaddr_rng, false, read_end);
            if (s.any_byte_bad) {
                net.good_read = false;
                break;
            }
            const flow = try disasm.ctrl_flow.fromCode(t.arena, mask, to_exit, t.snap.arch, vaddr_rng.min, s.data);
            for (flow.exit_points) |point| {
                if (!inScope(scope_ranges.items, point.jump_dest_vaddr -% base)) {
                    try traps.append(t.arena, .{ .flags = end, .vaddr = if (to_exit) point.vaddr else point.jump_dest_vaddr });
                }
            }
            if (!to_exit and !inScope(scope_ranges.items, vaddr_rng.max -% base)) {
                try traps.append(t.arena, .{ .flags = end, .vaddr = vaddr_rng.max });
            }
        }

        // the caller's frame, from the unwind
        if (net.good_read and !cs.stale and cs.concrete.len > 1) {
            const caller = cs.frames[cs.concrete[1]].regs;
            try traps.append(t.arena, .{ .flags = end, .vaddr = caller.rip });
            if (result) |r| if (!to_exit) {
                net.returns = .{ .thread = t.snap.thread, .process = t.snap.process, .arch = t.snap.arch, .module_base = base, .result = r, .ip = caller.rip, .sp = caller.rsp };
            };
        } else net.good_read = false;
        net.traps = traps.items;
        return net;
    }
};

fn inScope(ranges: []const Range, voff: u64) bool {
    for (ranges) |r| {
        if (r.contains(voff)) return true;
    }
    return false;
}
