//! Single steps: one thread stepped alone until its RIP moves, which a
//! run does to get a thread off a breakpoint or past a trap, and the
//! `single_step` message. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (the single-step loops of
//! `d_ctrl_thread__run`, `d_ctrl_thread__single_step`, and the stop event
//! both record) at d33d0a49 (MIT; Epic Games Tools).
const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const hits = @import("hits.zig");
const thrown = @import("thrown.zig");
const next_event = @import("next_event.zig");
const output_pipe = @import("output_pipe.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const Msg = types.Msg;
const Handle = types.Handle;
const EventCause = types.EventCause;

/// How a single step ended: the last event taken, and the cause of the
/// stop it makes, or `.null` where the step was done.
pub const Step = struct { ev: ?demon.Event = null, cause: EventCause = .null };

/// Single-steps `thread` alone until its RIP moves. `stuck` is the
/// stepping of a thread already on a breakpoint, which also stops when
/// the thread ends.
pub fn past(c: *Ctrl, arena: Allocator, m: *const Msg, thread: Handle, stuck: bool) Allocator.Error!Step {
    const only = try arena.dupe(Handle, &.{thread});
    var ctrls: demon.RunCtrls = .{ .run_entities = only, .run_entities_are_unfrozen = true };
    const pre = c.ipFromThread(thread);
    var post = pre;
    while (true) {
        if (post == pre) ctrls.single_step_thread = thread;
        const ev = try next_event.next(c, arena, m, &ctrls);
        post = c.ipFromThread(thread);
        switch (ev.kind) {
            .exit_thread => if (stuck and ev.thread.eql(thread)) return .{ .ev = ev, .cause = .@"error" },
            .@"error", .exception, .trap, .halt => return .{ .ev = ev, .cause = EventCause.fromDemon(ev.kind) },
            .single_step => if (ev.thread.eql(thread)) return .{ .ev = ev },
            else => {},
        }
    }
}

/// `d_ctrl_thread__single_step`: the message's thread steps one
/// instruction; a breakpoint there stops it as a user breakpoint.
pub fn singleStep(c: *Ctrl, arena: Allocator, m: *const Msg) Allocator.Error!void {
    c.exception = null;
    try c.pushEvents(&.{.{ .kind = .started, .msg_id = m.msg_id }});
    const thread: Handle = if (types.isDump(m.entity)) .zero else m.entity;
    var stop: ?demon.Event = null;
    var cause: EventCause = .null;
    if (!thread.isZero()) {
        const only = try arena.dupe(Handle, &.{thread});
        var ctrls: demon.RunCtrls = .{ .run_entities = only, .run_entities_are_unfrozen = true };
        const pre = c.ipFromThread(thread);
        var post = pre;
        while (stop == null) {
            if (post == pre) ctrls.single_step_thread = thread;
            const ev = try next_event.next(c, arena, m, &ctrls);
            post = c.ipFromThread(thread);
            cause = switch (ev.kind) {
                .@"error" => .@"error",
                .exception => .interrupted_by_exception,
                .halt => .interrupted_by_halt,
                .trap => .interrupted_by_trap,
                .breakpoint => .user_breakpoint,
                .single_step => .finished,
                else => continue,
            };
            stop = ev;
        }
    }
    if (stop) |ev| return pushStopped(c, m, ev, cause, .{});
    try c.pushEvents(&.{.{ .kind = .stopped, .cause = cause, .msg_id = m.msg_id }});
}

/// The `stopped` event of a run or a step that `ev` ended, `hit` the
/// breakpoint that stops it, if one does.
pub fn pushStopped(c: *Ctrl, m: *const Msg, ev: demon.Event, cause: EventCause, hit: hits.Hit) Allocator.Error!void {
    output_pipe.settle(c);
    c.exception = if (cause == .interrupted_by_exception) .of(ev) else null;
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    try c.pushEvents(&.{.{
        .kind = .stopped,
        .cause = cause,
        .msg_id = m.msg_id,
        .entity = ev.thread,
        .parent = ev.process,
        .exception_code = ev.code,
        .exception_kind = ev.exception_kind,
        .vaddr_rng = .{ .min = ev.address, .max = ev.address },
        .rip_vaddr = ev.instruction_pointer,
        .u64_code = hit.id,
        .bp_flags = hit.flags,
        .of_module = cause == .user_breakpoint and (ev.kind == .load_module or ev.kind == .unload_module),
        .string = if (cause == .interrupted_by_exception) ev.string else hit.why,
        .thrown = if (cause == .interrupted_by_exception) try thrown.read(c, scratch.allocator(), ev.process, ev.code, ev.exception_params[0..ev.exception_param_count]) else .{},
    }});
}
