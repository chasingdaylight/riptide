//! Running the debuggees until something stops them: a user breakpoint,
//! an entry point, an exception, a trap, a halt, or nothing left to run.
//! Ported from the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! (`d_ctrl_thread__run`) at d33d0a49 (MIT; Epic Games Tools) without its
//! stepping: no trap net, no spoofs, no stack-pointer checks. Threads on a
//! user breakpoint are stepped off it first, as there; breakpoints that
//! filter other threads are stepped past.
// cspell:ignore vaddr voff ctrls

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const entities = @import("entities.zig");
const resolve = @import("resolve.zig");
const entry = @import("entry.zig");
const next_event = @import("next_event.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const artifact = rstd.artifact;
const Msg = types.Msg;
const Handle = types.Handle;
const EventCause = types.EventCause;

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

    // threads already on a user breakpoint step off it first
    var stuck: std.ArrayList(Handle) = .empty;
    for (try c.store.ofKind(arena, .thread)) |t| {
        if (t.is_frozen) continue;
        const p = t.parent orelse continue;
        const rip = c.ipFromThread(t.handle);
        for (traps.items) |trap| {
            if (trap.process.eql(p.handle) and trap.vaddr == rip) {
                try stuck.append(arena, t.handle);
                break;
            }
        }
    }
    for (stuck.items) |t| {
        const step = try stepPast(c, arena, m, t, true);
        if (step.stop) |ev| {
            stop_event = ev;
            stop_cause = step.cause;
            break;
        }
    }

    // frozen threads stay where they are
    var frozen: std.ArrayList(Handle) = .empty;
    for (try c.store.ofKind(arena, .thread)) |t| {
        if (t.is_frozen) try frozen.append(arena, t.handle);
    }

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
            var filtered = false;
            if (!hard_stop and use_stepping_logic and ev.kind == .breakpoint) {
                for (entry_traps.items) |t| {
                    if (t.process.eql(ev.process) and t.vaddr == ev.instruction_pointer) hit_entry = true;
                }
                if (ev.user_data != 0) hit_user_bp = true;
                var filter_unselected_threads = false;
                for (traps.items) |t| {
                    if (!t.process.eql(ev.process) or t.vaddr != ev.instruction_pointer or t.id == 0) continue;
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
            }

            // a breakpoint filtered out: step past it and go on
            var filtered_stop = false;
            var filtered_cause: EventCause = .null;
            if (filtered) {
                const step = try stepPast(c, arena, m, ev.thread, false);
                if (step.stop) |s| {
                    ev = s;
                    filtered_stop = true;
                    filtered_cause = step.cause;
                    use_stepping_logic = false;
                }
            }

            const entry_stop = m.run_flags.stop_on_entry_point and hit_entry;
            if (entry_stop) use_stepping_logic = false;
            const user_bp_stop = !hard_stop and use_stepping_logic and hit_user_bp;

            const cause: EventCause = if (hard_stop)
                hard_stop_cause
            else if (filtered_stop)
                filtered_cause
            else if (exception_stop)
                .interrupted_by_exception
            else if (user_bp_stop)
                .user_breakpoint
            else if (entry_stop)
                .entry_point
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
    try c.pushEvents(&.{.{
        .kind = .stopped,
        .cause = stop_cause,
        .msg_id = m.msg_id,
        .entity = ev.thread,
        .parent = ev.process,
        .exception_code = ev.code,
        .exception_kind = ev.exception_kind,
        .vaddr_rng = .{ .min = ev.address, .max = ev.address },
        .rip_vaddr = ev.instruction_pointer,
        .u64_code = code,
    }});
}

const Step = struct { stop: ?demon.Event = null, cause: EventCause = .null };

/// Single-steps `thread` alone until its RIP moves; an event that stops
/// the run instead, and its cause. `stuck` is the stepping of threads
/// already on a breakpoint, which also stops when the thread ends.
fn stepPast(c: *Ctrl, arena: Allocator, m: *const Msg, thread: Handle, stuck: bool) !Step {
    const only = try arena.dupe(Handle, &.{thread});
    var ctrls: demon.RunCtrls = .{ .run_entities = only, .run_entities_are_unfrozen = true };
    const pre = c.ipFromThread(thread);
    var post = pre;
    while (true) {
        if (post == pre) ctrls.single_step_thread = thread;
        const ev = try next_event.next(c, arena, m, &ctrls);
        post = c.ipFromThread(thread);
        switch (ev.kind) {
            .exit_thread => if (stuck and ev.thread.eql(thread)) return .{ .stop = ev, .cause = .@"error" },
            .@"error", .exception, .trap, .halt => return .{ .stop = ev, .cause = EventCause.fromDemon(ev.kind) },
            .single_step => if (ev.thread.eql(thread)) return .{},
            else => {},
        }
    }
}
