//! The step commands: the selected thread checked, its trap net made, and
//! the run or single step that takes it; a net whose memory or debug info
//! was not read well is made again at the next tick, 100 times at most.
//! Ported from the RAD Debugger's `dbg_engine/dbg_engine_user.c` (`d_tick`:
//! `D_CmdKind_StepIntoInst` to `D_CmdKind_StepToExit`, `D_CmdKind_StepInto`
//! and `D_CmdKind_StepOver`) at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const path_maps = @import("../../project/path_maps.zig");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const place = @import("place.zig");
const Engine = @import("Engine.zig");
const Debugger = @import("Debugger.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const dbg_engine = debug.engine;
const trap_net = dbg_engine.trap_net;
const Cmd = Debugger.Cmd;
const RegBlock = rstd.arch.x64.RegBlock;
const StepPast = dbg_engine.step_past.StepPast;

/// The run a command asks for: `D_RunKind`, its flags and its traps.
pub const Run = struct {
    kind: Debugger.RunKind = .run,
    flags: dbg_engine.RunFlags = .{},
    traps: []const dbg_engine.Trap = &.{},
    returns: ?dbg_engine.returned.Expected = null,
};

/// The line a Step Into goes on from.
pub const Into = struct {
    thread: dbg_engine.Handle,
    line: LineAt,
    /// It is in a function to go past, on its way out.
    leaving: bool = false,
};

const LineAt = struct { module: u64, file_idx: u32, line_num: u32 };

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
pub fn plan(d: *Debugger, arena: Allocator, cmd: Cmd, past: []const StepPast) Allocator.Error!Plan {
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

    const net = if (cmd == .step_into_call)
        try dbg_engine.step_targets.netInto(e.ctrl, arena, s.thread, d.into_call) orelse return .{ .fail = "The line does not have that call any more." }
    else
        try trap_net.fromThread(e.ctrl, arena, kindOf(cmd), s.thread, past);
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

/// Keeps where a Step Into begins, as `cmd` is run.
pub fn beginInto(d: *Debugger, arena: Allocator, cmd: Cmd, past: []const StepPast) Allocator.Error!void {
    if (cmd == .step_out) if (d.into) |i| if (i.leaving) return;
    d.into = null;
    if (cmd != .step_into_line or past.len == 0) return;
    const s = d.stopped orelse return;
    const e = &(d.engine orelse return);
    var access: artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const at = try infoAt(e, arena, &access, s.process, s.vaddr) orelse return;
    d.into = .{ .thread = s.thread, .line = at.line orelse return };
}

/// The step that takes a Step Into past the function it has just come into,
/// or on from the line it is back at, where `past` has the function: a call
/// whose function is known only once it is made.
pub fn goPast(d: *Debugger, arena: Allocator, past: []const StepPast) Allocator.Error!?Cmd {
    const i = &(d.into orelse return null);
    const s = d.stopped orelse return null;
    if (d.running) return null;
    const ls = d.last_stop orelse return null;
    if (ls.cause != .finished) return null;
    const e = &(d.engine orelse return null);
    var access: artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const go = s.thread.eql(i.thread) and blk: {
        const at = try infoAt(e, arena, &access, s.process, s.vaddr) orelse break :blk false;
        if (i.leaving) break :blk if (at.line) |l| std.meta.eql(l, i.line) else false;
        if (at.rdi.firstVoffFromProcedure(at.rdi.procedureFromVoff(at.voff)) != at.voff) break :blk false;
        break :blk try dbg_engine.step_past.has(arena, at.rdi, at.voff, past);
    };
    if (!go) {
        d.into = null;
        return null;
    }
    // not a stop to go to
    d.place_new = false;
    d.place_pending = false;
    d.place_none = false;
    i.leaving = !i.leaving;
    return if (i.leaving) .step_out else .step_into_line;
}

const InfoAt = struct { rdi: *const rstd.rdi.Parsed, voff: u64, line: ?LineAt };

/// The debug information at `vaddr`, kept until `access` closes.
fn infoAt(e: *Engine, arena: Allocator, access: *artifact.Access, process: dbg_engine.Handle, vaddr: u64) Allocator.Error!?InfoAt {
    const m = try place.moduleOf(e, arena, process, vaddr) orelse return null;
    if (m.key.isZero()) return null;
    const p = try e.di.rdiFromKey(access, m.key, true, 0) orelse return null;
    const voff = vaddr - m.base;
    const l = dbg_engine.lines.lineFromVoff(p, voff);
    return .{ .rdi = p, .voff = voff, .line = if (l) |x| .{ .module = m.base, .file_idx = x.file_idx, .line_num = x.line_num } else null };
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
    return moveThread(d, &block);
}

/// Gives the stopped thread the registers `block`, which have it elsewhere;
/// what the status says where they cannot be written.
pub fn moveThread(d: *Debugger, block: *const RegBlock) Allocator.Error!?[]const u8 {
    const s = &(d.stopped orelse return null);
    const e = d.engine orelse return null;
    if (!try e.ctrl.threadWriteRegs(s.thread, block)) return "The thread's registers could not be written.";
    // the views follow the thread to its new place
    s.vaddr = block.rip;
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
