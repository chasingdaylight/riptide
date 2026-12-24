//! The text view's part of the value hover: the expression the mouse
//! rests on, while a thread is stopped, kept for the hover where it has a
//! value in the debuggee. After the "hover eval" of `rd_code_slice`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const text = @import("rstd").text;
const Evaluator = @import("../Evaluator.zig");
const Frame = @import("../../Frame.zig");
const at = @import("at.zig");
const tokens = @import("tokens.zig");
const views = @import("../watch/views.zig");

const core = ui.core;

/// Whether `e`, of an expression found or selected (`explicit`), shows:
/// it has no messages, and a value in the debuggee's memory or registers
/// unless selected.
pub fn shows(e: *const eval.core.Eval, explicit: bool) bool {
    if (e.msgs.max_kind != .null) return false;
    if (explicit) return true;
    const k = e.space.kind;
    return e.irtree.mode != .null and (k == Evaluator.space_kind.memory or k == Evaluator.space_kind.registers);
}

/// Keeps the expression of `buf`, a file named `path`, under `hover`.
pub fn follow(fr: *Frame, s: *core.State, buf: *const text.Buffer, path: []const u8, hover: ?ui.editor.Hover) core.Error!void {
    return followIn(fr, s, buf, .fromPath(path), hover);
}

/// `follow`, of a text in `lang`; the table floats at the start of the
/// expression, as the reference's (`mouse_expr_baseline_pos`).
pub fn followIn(fr: *Frame, s: *core.State, buf: *const text.Buffer, lang: tokens.Lang, hover: ?ui.editor.Hover) core.Error!void {
    const hv = hover orelse return;
    const a = s.buildArena();
    const found = try at.mouseIn(a, buf, lang, hv.off) orelse return;
    const tables = &fr.debugger.tables;
    try tables.hover.setAtMouse(found.text);
    if (fr.debugger.stack.selectedRow() == null) return;
    const x = try hv.xOf(s, found.min);
    if (fr.debugger.dap.session != null) {
        if (try dapQuery(fr, a, found.text) == null) return;
        return tables.hover.set(s.input.now_us, false, .{ .x = x, .y = hv.anchor.y }, found.text);
    }
    const c = try tables.evaluator.scope(s.build_index, views.inputOf(fr));
    const e = try eval.bundles.evalFromString(c, found.text);
    if (!shows(&e, found.explicit)) return;
    try tables.hover.set(s.input.now_us, false, .{ .x = x, .y = hv.anchor.y }, found.text);
}

/// `text` as a debug adapter's value, as an expression of its row; null
/// until it has one, or where it has none.
pub fn dapQuery(fr: *Frame, a: std.mem.Allocator, expr: []const u8) std.mem.Allocator.Error!?[]const u8 {
    const ds = fr.debugger.dap.session orelse return null;
    const id = try ds.hover(expr) orelse return null;
    const e = ds.values.get(id) orelse return null;
    if (e.pending or e.failed) return null;
    return try a.print("dap[{d}]", .{id});
}
