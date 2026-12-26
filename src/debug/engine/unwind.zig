//! A thread's stack unwound into the registers of each frame. Ported from
//! the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! (`d_unwind_from_thread`, and the copy of the entities that
//! `d_call_stack_artifact_create` makes) at d33d0a49 (MIT; Epic Games
//! Tools), for x64 threads, and x86 ones here too. The unwinding itself is rstd's `unwind`.
const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const info = @import("../info/__root__.zig");
const Ctrl = @import("Ctrl.zig");
const memory = @import("memory.zig");

const Allocator = std.mem.Allocator;
const uw = rstd.unwind;
const Arch = rstd.arch.Arch;
const RegBlock = rstd.arch.x64.RegBlock;
const Handle = types.Handle;
const Range = rstd.demon.Range;

/// What an unwind reads of the entities, copied so that it runs without
/// their lock.
pub const Snapshot = struct {
    thread: Handle = .zero,
    process: Handle = .zero,
    arch: Arch = .null,
    modules: []const Module = &.{},

    pub const Module = struct {
        handle: Handle,
        vaddr_range: Range,
        dbgi_key: info.Key,
    };

    /// The module holding `vaddr`; `d_module_from_process_vaddr`.
    pub fn moduleFromVaddr(s: Snapshot, vaddr: u64) ?Module {
        for (s.modules) |m| {
            if (m.vaddr_range.min <= vaddr and vaddr < m.vaddr_range.max) return m;
        }
        return null;
    }
};

pub const SnapshotError = Allocator.Error || error{NoThread};

/// The thread `thread`, its process and that process's modules.
pub fn snapshot(c: *Ctrl, arena: Allocator, thread: Handle) SnapshotError!Snapshot {
    const store = c.lockEntities();
    defer c.unlockEntities();
    const t = store.fromHandle(thread) orelse return error.NoThread;
    if (t.kind != .thread) return error.NoThread;
    const p = t.ancestorFromKind(.process) orelse return error.NoThread;
    var modules: std.ArrayList(Snapshot.Module) = .empty;
    var m = p.first;
    while (m) |x| : (m = x.next) {
        if (x.kind != .module) continue;
        try modules.append(arena, .{ .handle = x.handle, .vaddr_range = x.vaddr_range, .dbgi_key = try c.dbgiKeyFromModule(x) });
    }
    return .{ .thread = thread, .process = p.handle, .arch = t.arch, .modules = modules.items };
}

/// `D_UnwindFrame`: a frame's registers and its canonical frame address.
pub const Frame = struct {
    regs: RegBlock,
    cfa: u64 = 0,
};

/// `D_Unwind`.
pub const Unwind = struct {
    frames: []Frame = &.{},
    /// The unwind stopped at a frame it could not step out of.
    failed: bool = false,
    /// The frames found are shown though it failed: of a kernel dump, which
    /// may lack a part of a stack or the program a driver was called by.
    partial: bool = false,
    /// It failed while the debuggees ran, so it is worth trying again.
    stale: bool = false,
};

/// The canonical frame address of `thread`'s own frame; 0 where unknown.
pub fn cfaFromThread(c: *Ctrl, arena: Allocator, thread: Handle) Allocator.Error!u64 {
    const snap = snapshot(c, arena, thread) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoThread => return 0,
    };
    const u = try fromThread(c, arena, snap, 1);
    return if (u.frames.len != 0) u.frames[0].cfa else 0;
}

/// `d_unwind_from_thread`, after `max_steps` frames if it has more.
pub fn fromThread(c: *Ctrl, arena: Allocator, snap: Snapshot, max_steps: usize) Allocator.Error!Unwind {
    var scratch_state = std.heap.ArenaAllocator.init(c.gpa);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();
    const mem_gen = c.memGen();
    const reg_gen = c.regGen();
    var out: Unwind = .{ .failed = true, .partial = types.isDump(snap.process) and c.machines.hasKernel(snap.process) };
    var frames: std.ArrayList(Frame) = .empty;

    if (snap.arch == .x64 or snap.arch == .x86) {
        var regs = try c.regBlock(snap.thread);
        try frames.append(arena, .{ .regs = regs });
        out.failed = false;
        var access: rstd.artifact.Access = .init(c.gpa);
        defer access.close(c.io);
        const images = try scratch.alloc(uw.Range, if (snap.arch == .x86) snap.modules.len else 0);
        for (images, snap.modules[0..images.len]) |*o, m| o.* = .{ .min = m.vaddr_range.min, .max = m.vaddr_range.max };
        var map: uw.MemoryMap = .{};
        defer map.deinit(c.gpa);
        while (!out.failed and frames.items.len <= max_steps) {
            const start_ip = regs.rip;
            const start_sp = regs.rsp;
            if (start_ip == 0 and frames.items.len > 1) break;

            // ip -> module, its unwind data and its TLS
            var unwinder: uw.Unwinder = if (snap.arch == .x86) .pe_x86 else .null;
            var module_info: uw.ModuleInfo = .{ .is_top = frames.items.len == 1, .images = images };
            var tls_vaddr: u64 = 0;
            if (snap.moduleFromVaddr(start_ip)) |m| {
                const mi = try c.modules.get(scratch, m.handle);
                // of a dump's module the image, and the debug info, may be still to come
                const missing = snap.arch == .x64 and mi.pdatas.len == 0;
                if (types.isDump(m.handle)) c.machines.dumps.walked(m.handle, missing);
                // every driver has unwind data: without it the next frame would be a guess
                if (missing and out.partial) {
                    out.failed = true;
                    break;
                }
                const elf = types.isRemote(m.handle);
                if (snap.arch == .x64) unwinder = if (elf) .elf_x64 else .pe_x64;
                module_info.base_vaddr = m.vaddr_range.min;
                module_info.pdata = if (mi.pdatas.len != 0) mi.pdatas else null;
                tls_vaddr = c.moduleTlsVaddr(snap.thread, m.handle) orelse 0;
                if ((snap.arch == .x86 or elf) and !m.dbgi_key.isZero()) {
                    if (try c.di.rdiFromKey(&access, m.dbgi_key, true, 0)) |p| module_info.frames = rstd.rdi.frames.table(p);
                }
            }

            // every ten frames, start over from the next 4 KiB of stack
            if (frames.items.len % 10 == 0) {
                const top = std.mem.alignBackward(u64, start_sp, memory.page_size);
                if (!map.has(.{ .min = top, .max = top +| memory.page_size })) {
                    map.clear();
                    try map.push(c.gpa, top, try memory.dataFromRange(c, scratch, snap.process, top, top +| memory.page_size));
                }
            }

            // one step, reading what it misses until it is good or fails
            var step_good = false;
            while (!out.failed and !step_good) {
                const restore = regs;
                var cfa: u64 = 0;
                const step = uw.step(unwinder, snap.arch, &map, module_info, tls_vaddr, std.mem.asBytes(&regs), &cfa);
                if (step.status != .good) regs = restore;
                switch (step.status) {
                    .failed_memory_read => {
                        if (try readMissed(c, scratch, &map, snap.process, step.missed_read)) continue;
                        // it may do without what is not there, once it knows
                        if (!try map.markAbsent(c.gpa, step.missed_read)) out.failed = true;
                    },
                    .@"error" => out.failed = true,
                    .good => {
                        frames.items[frames.items.len - 1].cfa = cfa;
                        step_good = true;
                    },
                }
            }

            // keep a step that went somewhere: a new ip or sp, not ip 0
            const progress = regs.rip != start_ip or regs.rsp != start_sp;
            if (step_good and progress and regs.rip != 0) try frames.append(arena, .{ .regs = regs });
            // nothing called it; the reference goes on after a first frame, and fails
            if (!progress or (regs.rip == 0 and start_ip != 0)) break;
        }
    }

    if (out.failed and (c.regGen() != reg_gen or c.memGen() != mem_gen)) out.stale = true;
    out.frames = frames.items;
    return out;
}

/// Reads the 4 KiB pages around a missed range into `map`, or else the
/// range alone; false where neither reads.
fn readMissed(c: *Ctrl, scratch: Allocator, map: *uw.MemoryMap, process: Handle, missed: uw.Range) Allocator.Error!bool {
    // the last page of the address space holds no memory
    if (missed.max > std.math.maxInt(u64) - memory.page_size) return false;
    const lo = std.mem.alignBackward(u64, missed.min, memory.page_size);
    const hi = std.mem.alignForward(u64, missed.max, memory.page_size);
    const rounded = try memory.dataFromRange(c, scratch, process, lo, hi);
    if (rounded.len == hi - lo) {
        try map.push(c.gpa, lo, rounded);
        return true;
    }
    const exact = try memory.dataFromRange(c, scratch, process, missed.min, missed.max);
    if (exact.len == missed.max - missed.min and exact.len != 0) {
        try map.push(c.gpa, missed.min, exact);
        return true;
    }
    return false;
}
