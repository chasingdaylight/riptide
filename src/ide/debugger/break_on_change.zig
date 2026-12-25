//! Break When Value Changes (#695): a breakpoint on the writes of a value,
//! the command's expression, the watch table's at the cursor, or the bytes
//! selected in the Memory view. Ported from
//! `RD_CmdKind_BreakWhenValueChanges` of `rd_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. Not the reference's: what the
//! processor cannot watch is refused, where the reference watches the first
//! bytes; and the expression is kept only where it is the name of
//! a variable in a module, since another's address changes with the frame:
//! the address is kept for those.

const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const engine = @import("../../debug/engine/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const go_to = @import("memory/go_to.zig");
const memory_view = @import("memory/view.zig");
const table = @import("watch/table.zig");
const watch_views = @import("watch/views.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;

pub fn run(fr: *Frame, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    var expr = regs.string;
    if (expr.len == 0) if (fr.panel_frame.states.find(table.TabState, regs.tab)) |st| {
        expr = st.selected();
    };
    var at: Target = undefined;
    if (expr.len != 0) {
        const ev = &fr.debugger.tables.evaluator;
        ev.invalidate();
        defer ev.invalidate();
        at = targetOf(try ev.scope(0, watch_views.inputOf(fr)), arena, expr) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NoAddress => return fr.setStatus(try arena.print("{s} has no address to watch", .{expr})),
        };
    } else if (memory_view.selectionOf(fr, regs.tab)) |r| {
        at = .{ .vaddr = r.min, .size = r.len(), .text = try arena.print("0x{x}", .{r.min}) };
    } else return fr.setStatus("Break When Value Changes needs an expression");

    const p = try fr.projects.get(io);
    var used: usize = 0;
    for (p.settings.debugging.breakpoints.items) |b| {
        if (!b.enabled or !(b.break_on_write or b.break_on_read or b.break_on_execute)) continue;
        if (b.break_on_write and std.mem.eql(u8, b.address, at.text)) return fr.setStatus("A breakpoint is there already");
        used += 1;
    }
    const what = if (expr.len != 0) expr else at.text;
    if (used >= engine.data_traps.max) return fr.setStatus("Not added: the processor watches four places at once, all taken");
    if (try engine.data_traps.refusal(arena, at.vaddr, at.size)) |why| return fr.setStatus(try arena.print("Not added: {s} {s}", .{ what, why }));
    p.addWriteBreakpoint(io, at.text, @intCast(at.size), if (std.mem.eql(u8, what, at.text)) "" else what) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => return fr.setStatus("The change is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
    fr.setStatus(try arena.print("Breakpoint on the writes of {s} ({d} byte{s})", .{ what, at.size, if (at.size == 1) "" else "s" }));
}

pub const Target = struct { vaddr: u64, size: u64, text: []const u8 };

/// Where the value of `expr` is and the text a breakpoint there keeps.
pub fn targetOf(c: *eval.Ctx, arena: Allocator, expr: []const u8) (Allocator.Error || error{NoAddress})!Target {
    const e = try eval.bundles.evalFromString(c, expr);
    if (e.msgs.max_kind != .null or e.irtree.mode != .offset or e.space.eql(c.base.thread_reg_space)) return error.NoAddress;
    const vaddr = e.value.int;
    const size = eval.types.keys.byteSizeFromKey(c, e.irtree.type_key);
    if (vaddr == 0 or size == 0) return error.NoAddress;
    const in_module = for (c.base.modules) |*m| {
        if (m.vaddr_range.min <= vaddr and vaddr < m.vaddr_range.max) break true;
    } else false;
    const is_name = for (expr) |ch| {
        if (!std.ascii.isAlphanumeric(ch) and std.mem.findScalar(u8, "_.:", ch) == null) break false;
    } else true;
    return .{ .vaddr = vaddr, .size = size, .text = if (in_module and is_name) expr else try arena.print("0x{x}", .{vaddr}) };
}
