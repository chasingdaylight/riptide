//! Running the debuggees until something stops them: a user breakpoint,
//! an entry point, an exception, a trap, a halt, the end of a step, or
//! nothing left to run. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_ctrl_thread__run`) at d33d0a49 (MIT;
//! Epic Games Tools), with its trap nets and stack-pointer checks and
//! without its spoofs, which the reference turns off there. Threads on a
//! user breakpoint are stepped off it first; breakpoints that filter other
//! threads, and trap-net traps hit by other threads, are stepped past.
const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const resolve = @import("resolve.zig");
const data_traps = @import("data_traps.zig");
const hits = @import("hits.zig");
const entry = @import("entry.zig");
const exception_codes = @import("exception_codes.zig");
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

/// Says which user breakpoints `traps` are of, each once.
fn sayBound(c: *Ctrl, m: *const Msg, traps: []const demon.Trap) Allocator.Error!void {
    for (traps, 0..) |t, i| {
        const bp = resolve.userBpFromTrapId(m.user_bps, t.id) orelse continue;
        for (traps[0..i]) |x| {
            if (x.id == t.id) break;
        } else try c.pushEvents(&.{.{ .kind = .breakpoint_bound, .msg_id = m.msg_id, .u64_code = bp.id }});
    }
}

/// `d_ctrl_thread__run`.
pub fn run(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    // a crash dump stays as it is while the others run
    const target_thread: Handle = if (types.isDump(m.entity)) .zero else m.entity;
    var stop_event: ?demon.Event = null;
    var stop_cause: EventCause = .null;
    var hit: hits.Hit = .{};
    if (c.exception) |x| c.give_exception = m.run_flags.give_exception or exception_codes.isThrow(x.code);

    // every breakpoint that resolves now
    var traps: std.ArrayList(demon.Trap) = .empty;
    {
        var access: artifact.Access = .init(c.gpa);
        defer access.close(c.io);
        for (try c.store.ofKind(arena, .process)) |p| {
            if (types.isDump(p.handle)) continue;
            // an address's expression is read in the thread the run is for
            const thread: Handle = if (p.handle.eql(m.parent)) target_thread else .zero;
            var it = p.first;
            while (it) |child| : (it = child.next) {
                switch (child.kind) {
                    .module => try resolve.appendModuleTraps(c, arena, &access, p.handle, thread, child, m.user_bps, &traps),
                    .breakpoint => try resolve.appendProgramTrap(arena, child, &traps),
                    else => {},
                }
            }
            try resolve.appendProcessTraps(c, arena, p, thread, m.user_bps, &traps);
        }
        try data_traps.keep(c, arena, m, &traps);
        try sayBound(c, m, traps.items);
    }

    // read before any thread moves, a stuck one included
    var sp_check_value = c.spFromThread(target_thread);

    // threads already on a user breakpoint step off it first; the target
    // thread stays where a trap-net trap is there too, for the net's logic
    var stuck: std.ArrayList(Handle) = .empty;
    var target_start_ip: ?u64 = null;
    for (try c.store.ofKind(arena, .thread)) |t| {
        if (t.is_frozen or types.isDump(t.handle)) continue;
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
        if (on_user_bp and on_net and is_target) target_start_ip = rip;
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
        if (t.is_frozen and !types.isDump(t.handle)) try frozen.append(arena, t.handle);
    }

    // the trap net, in the target thread's process
    for (m.traps) |t| try traps.append(arena, .{ .process = m.parent, .vaddr = t.vaddr });

    if (stop_event == null) {
        c.exception = null;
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
                .create_process => if (c.store.fromHandle(ev.process)) |p| try resolve.appendProcessTraps(c, arena, p, .zero, m.user_bps, &new_traps),
                .load_module => if (c.store.fromHandle(ev.module)) |mod| {
                    var access: artifact.Access = .init(c.gpa);
                    defer access.close(c.io);
                    try resolve.appendModuleTraps(c, arena, &access, ev.process, .zero, mod, m.user_bps, &new_traps);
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
                try data_traps.keep(c, arena, m, &traps);
                try sayBound(c, m, new_traps.items);
                ctrls.traps = traps.items;
            }

            const exception_stop = !hard_stop and use_stepping_logic and ev.kind == .exception;
            if (exception_stop) use_stepping_logic = false;

            // what a breakpoint hit
            var hit_entry = false;
            var hit_net = false;
            var hit_flags: TrapFlags = .{};
            hit = .{};
            const of_module = ev.kind == .load_module or ev.kind == .unload_module;
            if (of_module) hit = try hits.ofModule(c, arena, m, ev, ev.string);
            const module_stop = of_module and hit.stops;
            if (module_stop) ev.instruction_pointer = c.ipFromThread(ev.thread);
            if (!hard_stop and use_stepping_logic and ev.kind == .breakpoint) {
                for (entry_traps.items) |t| {
                    if (t.process.eql(ev.process) and t.vaddr == ev.instruction_pointer) hit_entry = true;
                }
                const at_start = ev.thread.eql(target_thread) and target_start_ip == ev.instruction_pointer;
                if (at_start) target_start_ip = null;
                hit = try hits.of(c, arena, m, ev, traps.items, at_start);
                if (!hit.stops and ev.process.eql(m.parent)) {
                    for (m.traps) |t| {
                        if (t.vaddr != ev.instruction_pointer) continue;
                        hit_net = true;
                        hit_flags = hit_flags.with(t.flags);
                    }
                }
            }

            // a breakpoint filtered out: step past it and go on; on a trap of
            // the net too, the net's step is the one
            var filtered_stop = false;
            var filtered_cause: EventCause = .null;
            if (hit.filtered and hit.on_trap and !hit_net) {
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
            const user_bp_stop = !hard_stop and use_stepping_logic and hit.stops;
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
            else if (user_bp_stop or module_stop)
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
    if (stop_cause != .user_breakpoint) hit = .{};
    try step.pushStopped(c, m, ev, stop_cause, hit);
}
