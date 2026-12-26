//! A thread's call stack: its unwound frames, each preceded by a frame for
//! every function inlined at its address, computed on the artifact cache's
//! workers. Ported from the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! (`d_call_stack_from_unwind`,
//! `d_call_stack_frame_from_unwind_and_inline_depth`,
//! `d_call_stack_artifact_create`, `d_call_stack_artifact_destroy`,
//! `d_call_stack_from_thread`) at d33d0a49 (MIT; Epic Games Tools).
const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");
const unwind = @import("unwind.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const RegBlock = rstd.arch.x64.RegBlock;
const Handle = types.Handle;

/// `D_CallStackFrame`: `inline_depth` is 0 for a concrete frame and counts
/// up to it for the frames inlined into it, which come before it.
pub const Frame = struct {
    unwind_count: u64 = 0,
    inline_depth: u64 = 0,
    regs: *const RegBlock,
    cfa: u64 = 0,
};

/// `D_CallStack`.
pub const CallStack = struct {
    frames: []const Frame = &.{},
    /// The indices in `frames` of the concrete frames, one per unwound one.
    concrete: []const usize = &.{},
    /// Whether it is of an earlier generation, computed anew meanwhile.
    stale: bool = false,

    /// `d_call_stack_frame_from_unwind_and_inline_depth`; where the frames
    /// inlined into the first concrete one start the list, the reference
    /// gives the concrete frame for the outermost of them, and this gives
    /// that inline frame.
    pub fn frameFromUnwindAndInlineDepth(cs: CallStack, unwind_count: u64, inline_depth: u64) ?*const Frame {
        if (unwind_count >= cs.concrete.len) return null;
        const at = cs.concrete[@intCast(unwind_count)];
        return &cs.frames[if (inline_depth <= at) at - @as(usize, @intCast(inline_depth)) else at];
    }
};

/// `d_call_stack_from_unwind`: RDIs not yet loaded give no inline frames.
pub fn fromUnwind(c: *Ctrl, arena: Allocator, snap: unwind.Snapshot, base: unwind.Unwind) Allocator.Error!CallStack {
    var access: artifact.Access = .init(c.gpa);
    defer access.close(c.io);
    var frames: std.ArrayList(Frame) = .empty;
    const concrete = try arena.alloc(usize, base.frames.len);
    for (base.frames, 0..) |*src, idx| {
        const rip = src.regs.rip;
        const first_inline = frames.items.len;
        if (snap.moduleFromVaddr(rip)) |m| {
            if (try c.di.rdiFromKey(&access, m.dbgi_key, false, 0)) |r| {
                var s = r.scopeFromVoff(rip - m.vaddr_range.min);
                while (s.inline_site_idx != 0) : (s = r.parentFromScope(s)) {
                    try frames.append(arena, .{ .unwind_count = idx, .regs = &src.regs, .cfa = src.cfa });
                }
            }
        }
        const inline_count = frames.items.len - first_inline;
        for (frames.items[first_inline..], 0..) |*f, i| f.inline_depth = inline_count - i;
        concrete[idx] = frames.items.len;
        try frames.append(arena, .{ .unwind_count = idx, .regs = &src.regs, .cfa = src.cfa });
    }
    return .{ .frames = frames.items, .concrete = concrete };
}

/// What an artifact owns: the arena its call stack lives in.
const Owned = struct {
    arena: std.heap.ArenaAllocator,
    call_stack: CallStack,
};

/// `d_call_stack_artifact_create`.
pub fn create(ctx: ?*anyopaque, key_bytes: []const u8, cancel: *const std.atomic.Value(bool), status: *artifact.Status, gen: *u64) artifact.Artifact {
    _ = cancel;
    _ = gen;
    // zwanzig-disable-next-line optional-unwrap -- the lookups always pass the engine
    const c: *Ctrl = @ptrCast(@alignCast(ctx.?));
    var thread: Handle = undefined;
    @memcpy(std.mem.asBytes(&thread), key_bytes[0..@sizeOf(Handle)]);
    const owned = build(c, thread) catch |err| {
        status.* = switch (err) {
            error.Retry => .need_retry,
            error.OutOfMemory, error.NoThread, error.Failed => .failed,
        };
        return .{};
    };
    if (c.wakeup_hook) |hook| hook(c.wakeup_ctx);
    return .{ .u64 = .{ @intFromPtr(owned), 0, 0, 0 } };
}

fn build(c: *Ctrl, thread: Handle) (unwind.SnapshotError || error{ Retry, Failed })!*Owned {
    const owned = try c.gpa.create(Owned);
    errdefer c.gpa.destroy(owned);
    owned.arena = .init(c.gpa);
    errdefer owned.arena.deinit();
    const a = owned.arena.allocator();
    const snap = try unwind.snapshot(c, a, thread);
    const pre_reg_gen = c.regGen();
    const pre_mem_gen = c.memGen();
    const u = try unwind.fromThread(c, a, snap, std.math.maxInt(usize));
    if (u.stale) return error.Retry;
    if (u.failed and !(u.partial and u.frames.len != 0)) return error.Failed;
    owned.call_stack = try fromUnwind(c, a, snap, u);
    if (c.regGen() != pre_reg_gen or c.memGen() != pre_mem_gen) return error.Retry;
    return owned;
}

/// `d_call_stack_artifact_destroy`.
pub fn destroy(ctx: ?*anyopaque, a: artifact.Artifact) void {
    // zwanzig-disable-next-line optional-unwrap -- the lookups always pass the engine
    const c: *Ctrl = @ptrCast(@alignCast(ctx.?));
    if (a.u64[0] == 0) return;
    const owned: *Owned = @ptrFromInt(a.u64[0]);
    owned.arena.deinit();
    c.gpa.destroy(owned);
}

/// `d_call_stack_from_thread`: the thread's call stack, alive until
/// `access` closes, computed anew as debug info loads, which tells of
/// frames and inline ones; empty and stale where none is known by `deadline_us`.
pub fn fromThread(c: *Ctrl, access: *artifact.Access, thread: Handle, high_priority: bool, wait_for_fresh: bool, deadline_us: u64) Allocator.Error!CallStack {
    const got = try c.cache.get(access, std.mem.asBytes(&thread), .{
        .create = c.makers.call_stack.create,
        .destroy = c.makers.call_stack.destroy,
        .ctx = c,
        .gen = c.memGen() + c.regGen() + c.di.loadGen(),
        .evict_threshold_us = 10_000_000,
        .flags = .{ .high_priority = high_priority, .wait_for_fresh = wait_for_fresh },
    }, deadline_us);
    if (got.artifact.u64[0] == 0) return .{ .stale = true };
    const owned: *const Owned = @ptrFromInt(got.artifact.u64[0]);
    var cs = owned.call_stack;
    cs.stale = got.stale;
    return cs;
}
