//! The step commands: the selected thread checked, its trap net made, and
//! the run or single step that takes it; a net whose memory or debug info
//! was not read well is made again at the next tick, 100 times at most.
//! Ported from the RAD Debugger's `dbg_engine/dbg_engine_user.c` (`d_tick`:
//! `D_CmdKind_StepIntoInst` to `D_CmdKind_StepToExit`, `D_CmdKind_StepInto`
//! and `D_CmdKind_StepOver`) at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const path_maps = @import("../../project/path_maps.zig");
const debug = @import("../../debug/__root__.zig");
const Debugger = @import("Debugger.zig");

const Allocator = std.mem.Allocator;
const dbg_engine = debug.engine;
const trap_net = dbg_engine.trap_net;
const Cmd = Debugger.Cmd;

/// The run a command asks for: `D_RunKind`, its flags and its traps.
pub const Run = struct {
    kind: Debugger.RunKind = .run,
    flags: dbg_engine.RunFlags = .{},
    traps: []const dbg_engine.Trap = &.{},
    returns: ?dbg_engine.returned.Expected = null,
};

pub const Plan = union(enum) {
    /// Nothing to do: a step while a step runs.
    none,
    run: Run,
    /// The net was not read well; the command waits for the next tick.
    retry,
    /// Why it cannot step, as the reference says it.
    fail: []const u8,
};

/// Step Into and Step Over as the line's or the instruction's.
pub fn lineOrInst(cmd: Cmd, prefer_disasm: bool) Cmd {
    const into = cmd == .step_into;
    if (prefer_disasm) return if (into) .step_into_inst else .step_over_inst;
    return if (into) .step_into_line else .step_over_line;
}

/// What the step command `cmd` does now, its traps in `arena`.
pub fn plan(d: *Debugger, arena: Allocator, cmd: Cmd) Allocator.Error!Plan {
    const s = d.stopped orelse return if (d.running) stepWhileRunning(d) else .{ .fail = "Must have a selected thread to step." };
    if (dbg_engine.isDump(s.thread)) return .{ .fail = "Cannot step a thread from a dump file." };
    if (d.running) return stepWhileRunning(d);
    const e = d.engine orelse return .{ .fail = "Must have a selected thread to step." };
    const frozen = blk: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        const t = store.fromHandle(s.thread) orelse break :blk null;
        break :blk t.is_frozen;
    } orelse return .{ .fail = "Must have a selected thread to step." };
    if (frozen) return .{ .fail = "Must thaw selected thread before stepping." };

    const net = try trap_net.fromThread(e.ctrl, arena, kindOf(cmd), s.thread);
    const good = net.good_read or !net.good_line_info;
    if (!good) {
        if (d.step_retries < 100) {
            d.step_retries += 1;
            return .retry;
        }
        d.step_retries = 0;
        return .{ .fail = "Could not successfully step." };
    }
    d.step_retries = 0;
    return .{ .run = .{ .kind = if (net.traps.len == 0) .single_step else .step, .traps = net.traps, .returns = net.returns } };
}

/// Once a step out has stopped, what the function it left returned.
pub fn takeReturned(d: *Debugger, arena: Allocator) Allocator.Error!void {
    const e = d.returns orelse return;
    const ls = d.last_stop orelse return;
    if (d.running or ls.cause != .finished) return;
    d.returns = null;
    const en = d.engine orelse return;
    if (!ls.entity.eql(e.thread)) return;
    const regs = try en.ctrl.regBlock(e.thread);
    d.returned = try dbg_engine.returned.at(en.ctrl, arena, &e, &regs);
    d.tables.evaluator.invalidate();
}

/// A step asked for while the debuggees run: refused after a run, and
/// nothing while a step goes on.
fn stepWhileRunning(d: *const Debugger) Plan {
    return if (d.last_run_kind == .run) .{ .fail = "Must halt before stepping." } else .none;
}

/// `set_next_statement` and `SetThreadIP`: the stopped thread's RIP set
/// to the first address of line `line` of `file`; what the status says
/// where it cannot be.
pub fn setNextStatement(d: *Debugger, arena: Allocator, file: []const u8, line: u32) Allocator.Error!?[]const u8 {
    const s = &(d.stopped orelse return "Must have a selected thread to set its next statement.");
    if (dbg_engine.isDump(s.thread)) return "Cannot write register values to dump file threads.";
    if (d.running) return "Must halt before setting the next statement.";
    const e = d.engine orelse return "Must have a selected thread to set its next statement.";
    const vaddr = for (try path_maps.sources(arena, e.maps.list, file)) |f| {
        if (try dbg_engine.resolve.vaddrFromFileLine(e.ctrl, arena, s.process, f, line)) |v| break v;
    } else return "No code for that line in the stopped program.";
    var block = try e.ctrl.regBlock(s.thread);
    block.rip = vaddr;
    if (!try e.ctrl.threadWriteRegs(s.thread, &block)) return "The thread's registers could not be written.";
    // the views follow the thread to its new place
    s.vaddr = vaddr;
    s.place = null;
    d.place_pending = true;
    d.stack.reset();
    d.tables.evaluator.invalidate();
    return null;
}

/// `cmd` is one of the six steps.
fn kindOf(cmd: Cmd) trap_net.Kind {
    return switch (cmd) {
        .step_into_inst => .step_into_inst,
        .step_over_inst => .step_over_inst,
        .step_into_line => .step_into_line,
        .step_over_line => .step_over_line,
        .step_out => .step_out,
        else => .step_to_exit,
    };
}
