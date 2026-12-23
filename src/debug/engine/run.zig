//! Running the debuggees until something stops them: a user breakpoint,
//! an entry point, an exception, a trap, a halt, the end of a step, or
//! nothing left to run. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_ctrl_thread__run`) at d33d0a49 (MIT;
//! Epic Games Tools), with its trap nets and stack-pointer checks and
//! without its spoofs, which the reference turns off there. Threads on a
//! user breakpoint are stepped off it first; breakpoints that filter other
//! threads, and trap-net traps hit by other threads, are stepped past.
// cspell:ignore vaddr voff ctrls
const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const resolve = @import("resolve.zig");
const entry = @import("entry.zig");
const next_event = @import("next_event.zig");
const step = @import("step.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const artifact = rstd.artifact;
const Msg = types.Msg;
const Handle = types.Handle;
const EventCause = types.EventCause;
const TrapFlags = types.TrapFlags;

/// `d_ctrl_thread__run`.
pub fn run(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    const target_thread = m.entity;
    var stop_event: ?demon.Event = null;
    var stop_cause: EventCause = .null;

    // every breakpoint that resolves now
    var traps: std.ArrayList(demon.Trap) = .empty;
    {
        var access: artifact.Access = .init(c.gpa);
        defer access.close(c.io);
        for (try c.store.ofKind(arena, .process)) |p| {
            var it = p.first;
            while (it) |child| : (it = child.next) {
                switch (child.kind) {
                    .module => try resolve.appendModuleTraps(c, arena, &access, p.handle, child, m.user_bps, &traps),
                    .breakpoint => try resolve.appendProgramTrap(arena, child, &traps),
                    else => {},
                }
            }
            try resolve.appendProcessTraps(arena, p.handle, m.user_bps, &traps);
        }
    }

    // read before any thread moves, a stuck one included
    var sp_check_value = c.spFromThread(target_thread);

    // threads already on a user breakpoint step off it first; the target
    // thread stays where a trap-net trap is there too, for the net's logic
    var stuck: std.ArrayList(Handle) = .empty;
    var target_on_user_bp_and_net = false;
    for (try c.store.ofKind(arena, .thread)) |t| {
        if (t.is_frozen) continue;
        const p = t.parent orelse continue;
        const rip = c.ipFromThread(t.handle);
        const on_user_bp = for (traps.items) |trap| {
            if (trap.process.eql(p.handle) and trap.vaddr == rip) break true;
        } else false;
        const on_net = for (m.traps) |trap| {
            if (trap.vaddr == rip) break true;
        } else false;
        const is_target = t.handle.eql(target_thread);
        if (on_user_bp and (!on_net or !is_target)) try stuck.append(arena, t.handle);
        if (on_user_bp and on_net and is_target) target_on_user_bp_and_net = true;
    }
    for (stuck.items) |t| {
        const s = try step.past(c, arena, m, t, true);
        if (s.cause != .null) {
            stop_event = s.ev;
            stop_cause = s.cause;
            break;
        }
    }

    // frozen threads stay where they are
    var frozen: std.ArrayList(Handle) = .empty;
    for (try c.store.ofKind(arena, .thread)) |t| {
        if (t.is_frozen) try frozen.append(arena, t.handle);
    }

    // the trap net, in the target thread's process
    for (m.traps) |t| try traps.append(arena, .{ .process = m.parent, .vaddr = t.vaddr });

    if (stop_event == null) {
        try c.pushEvents(&.{.{ .kind = .started, .msg_id = m.msg_id }});
        var entry_traps: std.ArrayList(demon.Trap) = .empty;
        var ctrls: demon.RunCtrls = .{
            .priority_thread = target_thread,
            .run_entities = frozen.items,
            .traps = traps.items,
            .ignore_previous_exception = true,
        };
        var loop_idx: usize = 0;
        while (true) : (loop_idx += 1) {
            if (loop_idx == 1) ctrls.priority_thread = .zero;
            var ev = try next_event.next(c, arena, m, &ctrls);

            var hard_stop = false;
            const hard_stop_cause = EventCause.fromDemon(ev.kind);
            var use_stepping_logic = false;
            var new_traps: std.ArrayList(demon.Trap) = .empty;
            switch (ev.kind) {
                .@"error", .halt, .single_step, .trap => hard_stop = true,
                .exception, .breakpoint => use_stepping_logic = true,
                .create_process => try resolve.appendProcessTraps(arena, ev.process, m.user_bps, &new_traps),
                .load_module => if (c.store.fromHandle(ev.module)) |mod| {
                    var access: artifact.Access = .init(c.gpa);
                    defer access.close(c.io);
                    try resolve.appendModuleTraps(c, arena, &access, ev.process, mod, m.user_bps, &new_traps);
                },
                .set_breakpoint => if (c.store.fromHandle(ev.process)) |p| {
                    var it = p.first;
                    while (it) |bp| : (it = bp.next) {
                        if (bp.kind == .breakpoint and bp.vaddr_range.min == ev.address and bp.vaddr_range.max == ev.address + ev.size and
                            @as(u32, @bitCast(bp.bp_flags)) == @as(u32, @bitCast(types.BreakpointFlags.fromTrapFlags(ev.flags))))
                        {
                            try resolve.appendProgramTrap(arena, bp, &new_traps);
                            break;
                        }
                    }
                },
                else => {},
            }

            // on the handshake of a launch that asks for it, the entry points
            if (m.run_flags.stop_on_entry_point and ev.kind == .handshake_complete) {
                const before = entry_traps.items.len;
                try entry.appendTraps(c, arena, m, ev.process, &entry_traps);
                if (entry_traps.items.len == before) hard_stop = true;
                try new_traps.appendSlice(arena, entry_traps.items[before..]);
            }
            if (new_traps.items.len != 0) {
                try traps.appendSlice(arena, new_traps.items);
                ctrls.traps = traps.items;
            }

            const exception_stop = !hard_stop and use_stepping_logic and ev.kind == .exception;
            if (exception_stop) use_stepping_logic = false;

            // what a breakpoint hit
            var hit_entry = false;
            var hit_user_bp = false;
            var hit_net = false;
            var hit_flags: TrapFlags = .{};
            var filtered = false;
            if (!hard_stop and use_stepping_logic and ev.kind == .breakpoint) {
                for (entry_traps.items) |t| {
                    if (t.process.eql(ev.process) and t.vaddr == ev.instruction_pointer) hit_entry = true;
                }
                if (ev.user_data != 0) hit_user_bp = true;
                var filter_unselected_threads = false;
                const is_target = ev.thread.eql(target_thread);
                for (traps.items) |t| {
                    if (!t.process.eql(ev.process) or t.vaddr != ev.instruction_pointer) continue;
                    if (is_target and target_on_user_bp_and_net) continue;
                    // the trap net's traps have no ID
                    if (t.id == 0) continue;
                    hit_user_bp = true;
                    if (resolve.userBpFromTrapId(m.user_bps, t.id)) |bp| {
                        if (bp.flags.break_selected_thread_only) filter_unselected_threads = true;
                    }
                }
                if (ev.address != 0) hit_user_bp = true;
                if (filter_unselected_threads and !ev.thread.eql(m.entity) and !m.entity.isZero()) {
                    hit_user_bp = false;
                    filtered = true;
                }
                if (!hit_user_bp and ev.process.eql(m.parent)) {
                    for (m.traps) |t| {
                        if (t.vaddr != ev.instruction_pointer) continue;
                        hit_net = true;
                        hit_flags = hit_flags.with(t.flags);
                    }
                }
            }

            // a breakpoint filtered out: step past it and go on
            var filtered_stop = false;
            var filtered_cause: EventCause = .null;
            if (filtered) {
                const s = try step.past(c, arena, m, ev.thread, false);
                ev = s.ev orelse ev;
                if (s.cause != .null) {
                    filtered_stop = true;
                    filtered_cause = s.cause;
                    use_stepping_logic = false;
                }
            }

            const entry_stop = m.run_flags.stop_on_entry_point and hit_entry;
            if (entry_stop) use_stepping_logic = false;
            const user_bp_stop = !hard_stop and use_stepping_logic and hit_user_bp;
            if (user_bp_stop) use_stepping_logic = false;

            // the trap net: other threads step past it; the target thread
            // takes it where the stack pointer is the one checked for
            const net_live = !hard_stop and use_stepping_logic and hit_net;
            const net_target = net_live and ev.thread.eql(target_thread);
            var step_past_net = net_live and !net_target;
            var use_net = false;
            if (net_target) {
                if (hit_flags.ignore_stack_pointer_check or c.spFromThread(target_thread) == sp_check_value) {
                    use_net = true;
                } else step_past_net = true;
            }
            if (use_net and hit_flags.save_stack_pointer_before) sp_check_value = c.spFromThread(target_thread);
            var single_step_stop = false;
            var single_step_cause: EventCause = .null;
            if (use_net and hit_flags.single_step_after_hit) {
                const s = try step.past(c, arena, m, target_thread, false);
                ev = s.ev orelse ev;
                if (s.cause != .null) {
                    single_step_stop = true;
                    single_step_cause = s.cause;
                    use_net = false;
                }
            }
            if (use_net and hit_flags.save_stack_pointer_after) sp_check_value = c.spFromThread(target_thread);
            const net_stop = use_net and hit_flags.end_stepping;

            var step_past_stop = false;
            var step_past_cause: EventCause = .null;
            if (step_past_net) {
                // the event stays the hit's, as the reference's inner one
                const s = try step.past(c, arena, m, ev.thread, false);
                if (s.cause != .null) {
                    step_past_stop = true;
                    step_past_cause = s.cause;
                }
            }

            const cause: EventCause = if (hard_stop)
                hard_stop_cause
            else if (filtered_stop)
                filtered_cause
            else if (single_step_stop)
                single_step_cause
            else if (step_past_stop)
                step_past_cause
            else if (exception_stop)
                .interrupted_by_exception
            else if (user_bp_stop)
                .user_breakpoint
            else if (entry_stop)
                .entry_point
            else if (net_stop)
                .finished
            else
                .null;
            if (cause != .null) {
                stop_event = ev;
                stop_cause = cause;
                break;
            }
        }
    }

    const ev = stop_event orelse return;
    var code: u64 = 0;
    if (stop_cause == .user_breakpoint) {
        if (resolve.userBpFromTrapId(m.user_bps, ev.user_data)) |bp| code = bp.id;
    }
    try step.pushStopped(c, m, ev, stop_cause, code);
}
