//! Go To Memory (#377): an expression found in the Memory view, which is
//! opened where there is none, its range cleared to the whole process.
//! The expression is the command's, or the cursor's of the watch table it
//! runs in; a right click on a debuggee's value in a table lists it.
//! Ported from `RD_CmdKind_GoToMemory` of `rd_frame` and
//! `rd_view_setting_addr_from_name` (`src/raddbg/raddbg_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools;
//! the view opened beside the Watch view rather than in the biggest panel.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const dap_sets = @import("../dap_sets.zig");
const memory_view = @import("view.zig");
const table = @import("../watch/table.zig");
const view_tabs = @import("../../view_tabs.zig");
const watch_views = @import("../watch/views.zig");
const Frame = @import("../../Frame.zig");

const Allocator = std.mem.Allocator;
const types = eval.types;

/// The lister's tag of the commands on a debuggee's value
/// (`memory_eval_commands`).
pub const commands_tag = "memory_eval_commands";

/// Go To Memory of `regs.string`, or of the cursor's expression in the
/// watch table `regs.tab`.
pub fn run(fr: *Frame, regs: ui.commands.Regs) Allocator.Error!void {
    const expr = if (regs.string.len != 0) regs.string else if (fr.panel_frame.states.find(table.TabState, regs.tab)) |st| st.selected() else "";
    if (expr.len == 0) return fr.setStatus("Go To Memory needs an expression");
    const t = try view_tabs.showBeside(fr, memory_view.name, watch_views.watch_name);
    try fr.tree.setTabExpr(t, "");
    try memory_view.goToExpr(fr, t.id, expr);
}

/// The address `text` names (`rd_view_setting_addr_from_name`): a
/// register's value, a variable's address, a pointer's value; null where
/// it does not evaluate.
pub fn addressOf(c: *eval.Ctx, text: []const u8) eval.core.Error!?u64 {
    const e = try eval.bundles.evalFromString(c, text);
    if (e.msgs.max_kind != .null) return null;
    if (dap_sets.entryOf(c, e)) |entry| return entry.address();
    const unwrapped = try types.ops.unwrap(c, e.irtree.type_key, types.ops.Unwrap.all_decorative);
    const pointer = types.kinds.isPointerOrRef(types.keys.kindFromKey(unwrapped));
    if (e.irtree.mode == .offset and !e.space.eql(c.base.thread_reg_space) and !pointer) return e.value.int;
    const v = try eval.bundles.valueEvalFromEval(c, e);
    return if (v.msgs.max_kind == .null) v.value.int else null;
}
