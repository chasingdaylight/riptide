//! Which user breakpoints a breakpoint event hit, and whether it stops for
//! one: a breakpoint for the selected thread alone, or one whose condition
//! is 0, is filtered. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_ctrl_thread__run`: "gather bp info",
//! "evaluate hit stop conditions") at d33d0a49 (MIT; Epic Games Tools),
//! but for each breakpoint on its own: in the reference one that filters
//! the hit does so for another without a condition at the same address.
//! RIPTIDE's own (#701): the hits a breakpoint lets go by, and those that
//! write a log message; and the breakpoints on a module's load or unload
//! (#871).

const std = @import("std");
const rstd = @import("rstd");
const eval_scope = @import("eval_scope.zig");
const output_pipe = @import("output_pipe.zig");
const paths = @import("paths.zig");
const resolve = @import("resolve.zig");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;

/// The hits of each breakpoint since the launch, by its place and
/// condition: its number changes as others are taken out.
pub const Counts = struct {
    map: std.AutoHashMapUnmanaged(u64, u64) = .empty,

    /// The number of this hit of `bp`, from 1.
    fn add(self: *Counts, gpa: Allocator, bp: *const types.Breakpoint) Allocator.Error!u64 {
        var h: std.hash.Wyhash = .init(bp.line);
        for ([_][]const u8{ bp.file_path, bp.vaddr_expr, bp.condition, bp.module, if (bp.flags.module_unload) "unload" else "" }) |s| {
            h.update(s);
            h.update("\x00");
        }
        const e = try self.map.getOrPutValue(gpa, h.final(), 0);
        e.value_ptr.* += 1;
        return e.value_ptr.*;
    }
};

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
    /// Of a data breakpoint or a module's, what it stops at.
    flags: types.BreakpointFlags = .{},
    /// Why its condition could not be evaluated, if it could not; at a
    /// module, its name and that.
    why: []const u8 = "",
};

/// The hit of `ev`. `at_start`: the event is of the trap the run started
/// on, which the user's breakpoints there are not hit by.
pub fn of(c: *Ctrl, arena: Allocator, m: *const types.Msg, ev: demon.Event, traps: []const demon.Trap, at_start: bool) Allocator.Error!Hit {
    var hit: Hit = .{};
    var x: Taking = .{ .c = c, .arena = arena, .m = m, .ev = ev };
    defer x.end();
    for (traps) |t| {
        // a trap net's have no ID
        if (t.id == 0 or !t.process.eql(ev.process)) continue;
        const in_code = t.flags == 0 and t.vaddr == ev.instruction_pointer and !at_start;
        const on_data = t.flags != 0 and ev.address != 0 and t.id == ev.user_data;
        if (!in_code and !on_data) continue;
        // the processor stops before what it is told to stop at runs
        if (in_code or (on_data and t.flags == demon.TrapFlags.break_on_execute)) hit.on_trap = true;
        const bp = resolve.userBpFromTrapId(m.user_bps, t.id) orelse {
            hit.stops = true;
            continue;
        };
        if (bp.flags.break_selected_thread_only and !m.entity.isZero() and !ev.thread.eql(m.entity)) {
            hit.filtered = true;
            continue;
        }
        try x.take(bp, &hit, on_data);
    }
    // a data breakpoint hit that is none of the user's is the program's
    if (ev.address != 0 and !hit.filtered) hit.stops = true;
    if (hit.stops) hit.filtered = false;
    return hit;
}

/// The breakpoints on a module that `ev`, the load or the unload of the one
/// at `path`, hits.
pub fn ofModule(c: *Ctrl, arena: Allocator, m: *const types.Msg, ev: demon.Event, path: []const u8) Allocator.Error!Hit {
    var hit: Hit = .{};
    // those a process has left as it ends are not unloaded
    if (ev.thread.isZero()) return hit;
    var x: Taking = .{ .c = c, .arena = arena, .m = m, .ev = ev };
    defer x.end();
    for (m.user_bps) |*bp| {
        if (bp.module.len == 0 or bp.flags.module_unload != (ev.kind == .unload_module)) continue;
        if (try isNamed(arena, bp.module, path)) try x.take(bp, &hit, true);
    }
    const name = paths.fileName(path);
    if (hit.stops) hit.why = if (hit.why.len == 0) name else try arena.print("{s}, and the breakpoint's condition could not be evaluated ({s})", .{ name, hit.why });
    return hit;
}

/// Whether the module at `path` is as `pattern` says.
fn isNamed(arena: Allocator, pattern: []const u8, path: []const u8) Allocator.Error!bool {
    const p = try paths.lowerSlashes(arena, std.mem.trim(u8, pattern, " \t"));
    const full = try paths.lowerSlashes(arena, path);
    return rstd.text.gitignore.glob(p, if (std.mem.findScalar(u8, p, '/') != null) full else paths.fileName(full));
}

/// The breakpoints an event hits, each taken in turn.
const Taking = struct {
    c: *Ctrl,
    arena: Allocator,
    m: *const types.Msg,
    ev: demon.Event,
    scope: ?*eval_scope.Scope = null,

    /// A hit of `bp`: its condition, its count and its message; `hit` is
    /// what it makes of the event, with its flags where `flagged`.
    fn take(x: *Taking, bp: *const types.Breakpoint, hit: *Hit, flagged: bool) Allocator.Error!void {
        const c = x.c;
        var why: []const u8 = "";
        const text = std.mem.trim(u8, bp.condition, " \t");
        if (text.len != 0) switch (try (try x.begun()).condition(x.arena, text)) {
            .zero => {
                hit.filtered = true;
                return;
            },
            .nonzero => {},
            .failed => |reason| why = reason,
        };
        const n = try c.hit_counts.add(c.gpa, bp);
        try c.pushEvents(&.{.{ .kind = .breakpoint_hit, .msg_id = x.m.msg_id, .u64_code = bp.id, .hits = n }});
        // one whose condition has no value stops whatever else it has
        if (why.len == 0 and n <= bp.ignore_hits) {
            hit.filtered = true;
            return;
        }
        if (why.len == 0 and bp.log_message.len != 0) {
            const s = try x.begun();
            output_pipe.settle(c);
            try c.pushEvents(&.{.{ .kind = .output, .msg_id = x.m.msg_id, .string = try s.message(x.arena, bp.log_message) }});
            hit.filtered = true;
            return;
        }
        hit.stops = true;
        // the first that stops is the stop's; the others may have messages
        if (hit.id != 0) return;
        hit.id = bp.id;
        if (flagged) hit.flags = bp.flags;
        hit.why = why;
    }

    /// The evaluator for the event's thread, in the arena: its hooks point
    /// at it.
    fn begun(x: *Taking) Allocator.Error!*eval_scope.Scope {
        if (x.scope) |s| return s;
        const s = try x.arena.create(eval_scope.Scope);
        try s.begin(x.arena, x.c, x.ev.process, x.ev.thread, x.m.user_bps);
        x.scope = s;
        return s;
    }

    fn end(x: *Taking) void {
        if (x.scope) |s| s.end();
    }
};

test "a module is named by a pattern" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const path = "C:\\Program Files\\App\\Codec-7.dll";
    for ([_][]const u8{ "codec*.dll", "CODEC-?.DLL", " codec-7.dll ", "**/app/*.dll" }) |p| try std.testing.expect(try isNamed(a, p, path));
    for ([_][]const u8{ "codec", "app/*.dll", "" }) |p| try std.testing.expect(!try isNamed(a, p, path));
}
