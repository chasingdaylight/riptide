//! The thread selected at a stop that names none, as after Halt, Attach
//! and Detach: the one selected before where it is still there, else the
//! first there is. After the RAD Debugger's `D_EventKind_Stopped` in
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const Debugger = @import("Debugger.zig");

const Allocator = std.mem.Allocator;
const Handle = debug.engine.Handle;

/// A thread to be selected, once the control thread is done with the stop.
pub const Wait = struct {
    /// The thread selected before.
    prev: ?Debugger.Stopped = null,
    /// The stop was for the engine's own sake: the status stays.
    quiet: bool = false,

    /// After `prev`, whose place was of another stop.
    pub fn after(prev: ?Debugger.Stopped, quiet: bool) Wait {
        var p = prev;
        if (p) |*x| x.place = null;
        return .{ .prev = p, .quiet = quiet };
    }
};

/// Selects the thread waited for; its registers are read, so not before
/// the control thread lets others read them.
pub fn resolve(d: *Debugger) Allocator.Error!void {
    const w = d.thread_wait orelse return;
    const e = d.engine orelse return;
    if (!e.ctrl.idle()) return;
    d.thread_wait = null;
    const t = find(e.ctrl, if (w.prev) |p| p.thread else .zero) orelse return;
    d.stopped = .{ .thread = t.thread, .process = t.process, .vaddr = (try e.ctrl.regBlock(t.thread)).rip };
    d.place_pending = true;
    d.place_quiet = w.quiet;
    d.stack.reset();
    d.tables.evaluator.invalidate();
}

/// The thread `want` and its process, or the first of the first process
/// with one.
fn find(ctrl: *debug.engine.Ctrl, want: Handle) ?struct { thread: Handle, process: Handle } {
    const store = ctrl.lockEntities();
    defer ctrl.unlockEntities();
    if (store.fromHandle(want)) |t| if (t.kind == .thread) if (t.parent) |p| return .{ .thread = want, .process = p.handle };
    var p_it = store.root.first;
    while (p_it) |p| : (p_it = p.next) {
        if (p.kind != .process) continue;
        var it = p.first;
        while (it) |t| : (it = t.next) if (t.kind == .thread) return .{ .thread = t.handle, .process = p.handle };
    }
    return null;
}
