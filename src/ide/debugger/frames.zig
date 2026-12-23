//! The stopped thread's call stack as the Call Stack and Registers views
//! show it: each frame's function, place, address and registers, a
//! function inlined at an address a frame of its own before the one it is
//! inlined into (`d_call_stack_from_thread`, and the frames' lines as
//! `rd_code_view_build` and the call stack view find them,
//! `src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. The frame selected is the one whose
//! registers show.
// cspell:ignore vaddr

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const Engine = @import("Engine.zig");
const place = @import("place.zig");

const Allocator = std.mem.Allocator;
const Handle = debug.engine.Handle;
pub const RegBlock = rstd.arch.x64.RegBlock;
const call_stack = debug.engine.call_stack;

/// A frame: its place, its instruction's address and its registers.
pub const Row = struct {
    place: place.Place,
    vaddr: u64,
    regs: RegBlock,
    /// 0 for a concrete frame; for an inlined one, how deep it is.
    inline_depth: u64 = 0,
    /// How many concrete frames it is unwound from the thread's own; an
    /// inlined frame's is that of the frame it is inlined into.
    unwind_count: u64 = 0,
    /// Its canonical frame address: its concrete frame's.
    cfa: u64 = 0,
};

/// How many frames a stop waits for its call stack before it shows what it
/// has: about ten seconds of frames.
const max_tries = 600;

pub const Stack = struct {
    arena: std.heap.ArenaAllocator,
    rows: []const Row = &.{},
    /// Whether `rows` is all there is to have.
    done: bool = true,
    /// The registers' generation `rows` were found at.
    reg_gen: u64 = 0,
    tries: u32 = 0,
    selected: usize = 0,

    pub fn init(gpa: Allocator) Stack {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Stack) void {
        self.arena.deinit();
    }

    /// No call stack: nothing is stopped.
    pub fn clear(self: *Stack) void {
        _ = self.arena.reset(.retain_capacity);
        self.* = .{ .arena = self.arena };
    }

    /// A new stop: its call stack is to be found, its first frame selected.
    pub fn reset(self: *Stack) void {
        self.clear();
        self.done = false;
    }

    /// The frame selected, if there is one.
    pub fn selectedRow(self: *const Stack) ?*const Row {
        return if (self.selected < self.rows.len) &self.rows[self.selected] else null;
    }

    /// Finds the call stack of `thread` in `process`, without waiting: what
    /// is there now, asked for again until all of it is and the registers
    /// it read were not a stale copy kept while the control thread ran.
    pub fn resolve(self: *Stack, e: *Engine, process: Handle, thread: Handle) Allocator.Error!void {
        const gen = e.ctrl.regGen();
        if (self.done) {
            if (gen == self.reg_gen) return;
            self.tries = 0;
        }
        self.tries += 1;
        _ = self.arena.reset(.retain_capacity);
        const got = try rowsOf(e, self.arena.allocator(), process, thread, true);
        self.rows = got.rows;
        self.reg_gen = gen;
        // the control thread ends each batch by moving the generation on
        const fresh = e.ctrl.idle() and e.ctrl.regGen() == gen;
        self.done = (got.complete and fresh) or self.tries >= max_tries;
    }
};

/// `stale` where the stack itself is still coming.
pub const Got = struct { rows: []const Row, complete: bool, stale: bool };

/// The frames of `thread`'s call stack, in `arena`; not complete while the
/// stack, a fresh one, or a module's debug info is still coming.
pub fn rowsOf(e: *Engine, arena: Allocator, process: Handle, thread: Handle, high_priority: bool) Allocator.Error!Got {
    var access: rstd.artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const cs = try call_stack.fromThread(e.ctrl, &access, thread, high_priority, false, 0);
    if (cs.frames.len == 0) return .{ .rows = &.{}, .complete = false, .stale = cs.stale };
    const out = try arena.alloc(Row, cs.frames.len);
    var complete = !cs.stale;
    // the inlined frames of an unwound frame, counted from the first
    var inlined: u64 = 0;
    var unwind: ?u64 = null;
    for (cs.frames, out) |f, *r| {
        if (unwind != f.unwind_count) {
            unwind = f.unwind_count;
            inlined = f.inline_depth;
        }
        const rip = f.regs.rip;
        // a caller's address is after its call: its line is the call's
        const at = if (f.unwind_count > 0 and rip > 0) rip - 1 else rip;
        const inner: usize = @intCast(inlined - f.inline_depth);
        const found: place.Place = switch (try place.lookupIn(e, arena, process, at, inner)) {
            .found => |p| p,
            .pending => blk: {
                complete = false;
                break :blk .{};
            },
            .none => .{},
        };
        r.* = .{ .place = found, .vaddr = rip, .regs = f.regs.*, .inline_depth = f.inline_depth, .unwind_count = f.unwind_count, .cfa = f.cfa };
    }
    return .{ .rows = out, .complete = complete, .stale = cs.stale };
}
