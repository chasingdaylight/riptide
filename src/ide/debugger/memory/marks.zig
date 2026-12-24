//! The Memory view's marks, gathered from the stopped debuggee.

const std = @import("std");
const debug = @import("../../../debug/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const annotations = @import("annotations.zig");
const Frame = @import("../../Frame.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;
const Handle = debug.engine.Handle;

/// The marks over the bytes in view: the stack and frames of the stopped
/// thread, then the modules' procedures and globals, the locals, the ranges
/// the debuggee names, the variables' members, and the bytes not read.
pub fn of(fr: *Frame, c: *eval.Ctx, a: Allocator, viz: Range, space: eval.core.Space, bad: []const u64) eval.core.Error!annotations.Marks {
    var marks = try annotations.Marks.init(a, viz);
    const dbg = &fr.debugger;
    const stopped = dbg.stopped orelse return marks;
    // the stack and the debug info are the engine's
    if (dbg.dap.session != null) {
        try annotations.addUnmapped(&marks, a, bad);
        return marks;
    }
    try annotations.addStack(&marks, a, .{ .name = try threadName(fr, a, stopped.thread), .base = stackBase(fr, stopped.thread), .rows = dbg.stack.rows });
    try annotations.addProcedures(&marks, a, c);
    var vars: std.ArrayList(u32) = .empty;
    try annotations.addGlobals(&marks, a, c, &vars);
    try annotations.addLocals(&marks, a, c, space, &vars);
    if (dbg.engine) |*e| {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        if (store.fromHandle(stopped.process)) |p| try annotations.addDebuggee(&marks, a, p);
    }
    try annotations.addMembers(&marks, a, c, &vars);
    try annotations.addUnmapped(&marks, a, bad);
    return marks;
}

fn threadName(fr: *Frame, a: Allocator, thread: Handle) Allocator.Error![]const u8 {
    const e = if (fr.debugger.engine) |*e| e else return "";
    const store = e.ctrl.lockEntities();
    defer e.ctrl.unlockEntities();
    const t = store.fromHandle(thread) orelse return "";
    if (t.string.len != 0) return a.dupe(u8, t.string);
    return a.print("TID: {d}", .{t.os_id});
}

fn stackBase(fr: *Frame, thread: Handle) u64 {
    const e = if (fr.debugger.engine) |*e| e else return 0;
    const store = e.ctrl.lockEntities();
    defer e.ctrl.unlockEntities();
    const t = store.fromHandle(thread) orelse return 0;
    return t.stack_base;
}
