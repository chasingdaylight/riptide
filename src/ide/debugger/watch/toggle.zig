//! Toggle Watch Expression At Cursor: the selection, or the expression at
//! the cursor, taken out of the project's watches where it is one, else
//! added. After `toggle_watch_expr_at_cursor` and `toggle_watch_expr`
//! (`rd_frame`, `src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools; the
//! reference's watches are its watch tab's, here the project's.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const at = @import("../hover/at.zig");

const Allocator = std.mem.Allocator;

/// Toggles the expression at the cursor of the text tab `regs.tab`.
pub fn atCursor(fr: *Frame, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const t = fr.textTab(regs.tab) orelse return;
    const doc = fr.documents.find(t.expr) orelse return;
    const f = try at.cursor(arena, &doc.buf, doc.path) orelse return fr.setStatus("No expression at the cursor");
    try toggle(fr, arena, f.text);
}

/// Toggles the expression the mouse is on in a text, as the reference's
/// `toggle_watch_expr_at_mouse`.
pub fn atMouse(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const expr = fr.debugger.tables.hover.atMouse() orelse return fr.setStatus("No expression at the mouse");
    try toggle(fr, arena, try arena.dupe(u8, expr));
}

/// Takes `expr` out of the project's watches if it is one, else adds it.
pub fn toggle(fr: *Frame, arena: Allocator, expr: []const u8) Allocator.Error!void {
    const io = fr.io orelse return;
    const p = try fr.projects.get(io);
    const list = p.settings.debugging.watches.items;
    const index = for (list, 0..) |w, i| {
        if (std.mem.eql(u8, w, expr)) break i;
    } else null;
    const kept = if (index) |i| p.removeWatch(io, i) else p.setWatch(io, list.len, expr);
    kept catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => {
            fr.debugger.tables.evaluator.invalidate();
            return fr.setStatus("The watch is kept until the project's settings can be written");
        },
    };
    fr.debugger.tables.evaluator.invalidate();
    fr.setStatus(try arena.print("{s} {s}", .{ if (index == null) "Watching" else "No longer watching", expr }));
}
