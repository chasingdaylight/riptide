//! The marks of a file's debugger margins and what a click there does: the
//! breakpoints, the selected thread on every line of its frame's address
//! (an inlined function's and the lines it is inlined at), the other
//! threads of its process in the catchall margin, and the line a run goes
//! to; a click on an empty row puts a breakpoint there or runs to it, Shift
//! with a click on a breakpoint turns it off or on, and a click on another
//! thread selects it. After the margins of `rd_code_slice`
//! (`src/raddbg/raddbg_widgets.c`) and the threads' lines of
//! `rd_code_view_build` (`src/raddbg/raddbg_views.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const Debugger = @import("Debugger.zig");
const Frame = @import("../Frame.zig");
const place_mod = @import("place.zig");
const snapshot = @import("snapshot.zig");

const Allocator = std.mem.Allocator;
const Click = ui.editor.debug_margins.Click;
const Handle = debug.engine.Handle;
const Mark = ui.editor.debug_margins.Mark;
const Place = place_mod.Place;
const debugging = project_mod.debugging;

/// The most functions inlined at one address that are marked.
const max_inline = 16;

/// The marks of the margins of the file `path`, in `arena`.
pub fn marks(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error![]const Mark {
    const io = fr.io orelse return &.{};
    const p = if (fr.projects.current) |*p| p else return &.{};
    const here = try debugging.normalized(arena, "", try fr.projects.absolute(arena, io, path));
    const lines = &fr.debugger.lines;
    try lines.follow(fr, arena);
    var out: std.ArrayList(Mark) = .empty;
    for (p.settings.debugging.breakpoints.items, 0..) |b, i| {
        if (b.file.len == 0 or b.line == 0) continue;
        if (!std.mem.eql(u8, try debugging.normalized(arena, p.root, b.file), here)) continue;
        try out.append(arena, .{ .line = b.line - 1, .kind = .breakpoint, .disabled = !b.enabled, .unbound = unbound(&fr.debugger, &b), .id = i + 1 });
    }
    try selectedThread(fr, arena, here, &out);
    try otherThreads(fr, arena, here, &out);
    const d = &fr.debugger;
    if (d.run_to_line != 0 and std.mem.eql(u8, try debugging.normalized(arena, "", d.run_to_file.items), here)) {
        try out.append(arena, .{ .line = try lines.toNow(fr, d.run_to_file.items, d.run_to_line) - 1, .kind = .run_to });
    }
    return out.items;
}

/// Whether `b` stops nowhere in the programs debugged now.
pub fn unbound(d: *const Debugger, b: *const debugging.Breakpoint) bool {
    return b.enabled and b.bound == .no and d.active() and d.dap.session == null;
}

/// A thread's mark ID: its handle.
pub fn threadId(h: Handle) u64 {
    return @as(u64, h.gen) << 32 | h.index;
}

pub fn handleOf(id: u64) Handle {
    return .{ .gen = @intCast(id >> 32), .index = @intCast(id & 0xffff_ffff) };
}

/// Whether the last stop was a halt, a trap, an exception or a bug check,
/// which colors the selected thread's mark.
pub fn badStop(d: *const Debugger) bool {
    const why = if (d.last_stop) |e| e.cause else .null;
    return why == .interrupted_by_exception or why == .interrupted_by_trap or why == .interrupted_by_halt or why == .interrupted_by_bug_check;
}

/// The row of the line of `pl`, where it is now, if it is in the file
/// `here` and not marked yet in `out`.
fn newRow(fr: *Frame, arena: Allocator, out: *const std.ArrayList(Mark), pl: Place, here: []const u8, id: u64) Allocator.Error!?u32 {
    if (pl.line == 0 or !std.mem.eql(u8, try debugging.normalized(arena, "", pl.file), here)) return null;
    const row = try fr.debugger.lines.toNow(fr, pl.file, pl.line) - 1;
    for (out.items) |m| if (m.kind == .thread and m.id == id and m.line == row) return null;
    return row;
}

/// The selected thread at the frame selected in its call stack, on the
/// line of each function inlined at that frame's address and the one they
/// are in; its stop's place until the call stack is found.
fn selectedThread(fr: *Frame, arena: Allocator, here: []const u8, out: *std.ArrayList(Mark)) Allocator.Error!void {
    const d = &fr.debugger;
    const s = d.stopped orelse return;
    const bad = badStop(d);
    const id = threadId(s.thread);
    const stack = &d.stack;
    const sel = stack.selectedRow() orelse {
        const pl = s.place orelse return;
        if (try newRow(fr, arena, out, pl, here, id)) |row| try out.append(arena, .{ .line = row, .kind = .thread, .bad = bad, .id = id });
        return;
    };
    const unwound = sel.unwind_count != 0;
    if (try newRow(fr, arena, out, sel.place, here, id)) |row| try out.append(arena, .{ .line = row, .kind = .thread, .bad = bad, .unwound = unwound, .id = id });
    for (stack.rows) |r| {
        if (r.unwind_count != sel.unwind_count) continue;
        if (try newRow(fr, arena, out, r.place, here, id)) |row| try out.append(arena, .{ .line = row, .kind = .thread, .bad = bad, .unwound = unwound, .id = id });
    }
}

/// The stopped process's other threads, in the catchall margin, on each
/// line of their address.
fn otherThreads(fr: *Frame, arena: Allocator, here: []const u8, out: *std.ArrayList(Mark)) Allocator.Error!void {
    const d = &fr.debugger;
    const s = d.stopped orelse return;
    const e = if (d.engine) |*e| e else return;
    const list = blk: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        break :blk try snapshot.entitiesOf(arena, store);
    };
    for (list) |t| {
        if (t.schema != .thread or t.handle.eql(s.thread) or !t.process.eql(s.process)) continue;
        const rip = (try e.ctrl.regBlock(t.handle)).rip;
        const id = threadId(t.handle);
        var last: ?Place = null;
        for (0..max_inline) |inner| {
            const pl = switch (try place_mod.lookupIn(e, arena, t.process, rip, inner)) {
                .found => |pl| pl,
                .pending, .none => break,
            };
            // past the innermost, the function they are in, again
            if (last) |l| if (l.line == pl.line and std.mem.eql(u8, l.file, pl.file)) break;
            last = pl;
            if (try newRow(fr, arena, out, pl, here, id)) |row| try out.append(arena, .{ .line = row, .kind = .thread, .selected = false, .id = id });
        }
    }
}

/// What a click in the margins of `path` does: on an empty row of the
/// catchall margin, or a breakpoint, toggles the line's breakpoint; with
/// Shift on a breakpoint, turns it off or on; on an empty row of the
/// priority margin, runs to the line (`run_to_line`); on another thread,
/// selects it.
pub fn clicked(fr: *Frame, arena: Allocator, path: []const u8, click: Click, shown: []const Mark) Allocator.Error!void {
    if (click.mark) |i| {
        if (i >= shown.len) return;
        const m = shown[i];
        switch (m.kind) {
            .breakpoint => if (click.shift) return enable(fr, m.id, m.disabled),
            .thread => {
                if (!m.selected) try selectThread(fr, handleOf(m.id));
                return;
            },
            .run_to => return,
        }
    }
    const command = if (click.priority) "run_to_line" else "toggle_breakpoint";
    try fr.queue.push(command, .{ .string = try arena.print("{s}:{d}", .{ path, click.line + 1 }) });
}

/// `enable_cfg` or `disable_cfg` on breakpoint `id` (its number from 1).
pub fn enable(fr: *Frame, id: u64, on: bool) Allocator.Error!void {
    const io = fr.io orelse return;
    if (id == 0) return;
    const p = try fr.projects.get(io);
    p.setEntryEnabled(io, .breakpoint, @intCast(id - 1), on) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
}

/// Selects the thread `h`, in the process it is in.
pub fn selectThread(fr: *Frame, h: Handle) Allocator.Error!void {
    const e = if (fr.debugger.engine) |*e| e else return;
    const process = blk: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        const t = store.fromHandle(h) orelse return;
        const p = t.parent orelse return;
        break :blk p.handle;
    };
    try fr.debugger.selectThread(h, process);
}
