//! The text view's part of the value hover: the expression the mouse
//! rests on, while a thread is stopped, kept for the hover where it has a
//! value in the debuggee. After the "hover eval" of `rd_code_slice`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
// cspell:ignore irtree

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const text = @import("rstd").text;
const Evaluator = @import("../Evaluator.zig");
const Frame = @import("../../Frame.zig");
const at = @import("at.zig");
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
    const hv = hover orelse return;
    if (fr.debugger.stack.selectedRow() == null) return;
    const a = s.buildArena();
    const found = try at.mouse(a, buf, path, hv.off) orelse return;
    const tables = &fr.debugger.tables;
    const c = try tables.evaluator.scope(s.build_index, views.inputOf(fr));
    const e = try eval.bundles.evalFromString(c, found.text);
    if (!shows(&e, found.explicit)) return;
    try tables.hover.set(s.input.now_us, false, hv.anchor, found.text);
}
