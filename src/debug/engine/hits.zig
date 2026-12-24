//! Which user breakpoints a breakpoint event hit, and whether it stops for
//! one: a breakpoint for the selected thread alone, or one whose condition
//! is 0, is filtered. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_ctrl_thread__run`: "gather bp info",
//! "evaluate hit stop conditions") at d33d0a49 (MIT; Epic Games Tools),
//! but for each breakpoint on its own: in the reference one that filters
//! the hit does so for another without a condition at the same address.

const std = @import("std");
const rstd = @import("rstd");
const eval_scope = @import("eval_scope.zig");
const resolve = @import("resolve.zig");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;

/// What the event hit.
pub const Hit = struct {
    /// A breakpoint, the user's or the program's, that stops.
    stops: bool = false,
    /// The breakpoints hit are all filtered.
    filtered: bool = false,
    /// The thread is on a trap in the code, to be stepped off.
    on_trap: bool = false,
    /// The user breakpoint that stops, by its `id`; 0 for none.
    id: u64 = 0,
    /// Why its condition could not be evaluated, if it could not.
    why: []const u8 = "",
};

/// The hit of `ev`. `at_start`: the event is of the trap the run started
/// on, which the user's breakpoints there are not hit by.
pub fn of(c: *Ctrl, arena: Allocator, m: *const types.Msg, ev: demon.Event, traps: []const demon.Trap, at_start: bool) Allocator.Error!Hit {
    var hit: Hit = .{};
    // in the arena: the evaluator's hooks point at it
    var scope: ?*eval_scope.Scope = null;
    defer if (scope) |s| s.end();
    for (traps) |t| {
        // a trap net's have no ID
        if (t.id == 0 or !t.process.eql(ev.process)) continue;
        const in_code = t.flags == 0 and t.vaddr == ev.instruction_pointer and !at_start;
        const on_data = t.flags != 0 and ev.address != 0 and t.id == ev.user_data;
        if (!in_code and !on_data) continue;
        if (in_code) hit.on_trap = true;
        const bp = resolve.userBpFromTrapId(m.user_bps, t.id) orelse {
            hit.stops = true;
            continue;
        };
        if (bp.flags.break_selected_thread_only and !m.entity.isZero() and !ev.thread.eql(m.entity)) {
            hit.filtered = true;
            continue;
        }
        var why: []const u8 = "";
        const text = std.mem.trim(u8, bp.condition, " \t");
        if (text.len != 0) {
            const s = scope orelse blk: {
                const s = try arena.create(eval_scope.Scope);
                try s.begin(arena, c, ev.process, ev.thread, m.user_bps);
                scope = s;
                break :blk s;
            };
            switch (try s.condition(arena, text)) {
                .zero => {
                    hit.filtered = true;
                    continue;
                },
                .nonzero => {},
                .failed => |reason| why = reason,
            }
        }
        hit.stops = true;
        hit.id = bp.id;
        hit.why = why;
        break;
    }
    // a data breakpoint hit that is none of the user's is the program's
    if (ev.address != 0 and !hit.filtered) hit.stops = true;
    if (hit.stops) hit.filtered = false;
    return hit;
}
