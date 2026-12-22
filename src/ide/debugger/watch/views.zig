//! The views of watch tables (#251): Watch, the project's expressions,
//! edited in place; Locals, the selected frame's; Call Stack, the stopped
//! thread's frames, a click or Return on one selecting it and going to its
//! line; and Registers, the selected frame's. After the `watch`, `locals`,
//! `call_stack` and `registers` views of the RAD Debugger
//! (`src/raddbg/raddbg.mdesk`, `rd_view_ui` of `src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const text_view = @import("../../text_view.zig");
const Frame = @import("../../Frame.zig");
const Evaluator = @import("../Evaluator.zig");
const collections = @import("../collections.zig");
const table = @import("table.zig");

const core = ui.core;
const Context = ui.panels.View.Context;

pub const watch_name = "watch";
pub const locals_name = "locals";
pub const call_stack_name = "call_stack";
pub const registers_name = "registers";

fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

/// What the evaluator is made for this frame: the stopped thread at the
/// frame selected, and the project's watches.
pub fn inputOf(fr: *Frame) Evaluator.Input {
    const dbg = &fr.debugger;
    const watches = if (fr.projects.current) |*p| p.settings.debugging.watches.items else &.{};
    var in: Evaluator.Input = .{ .watches = watches };
    const st = dbg.stopped orelse return in;
    const row = dbg.stack.selectedRow() orelse return in;
    in.engine = if (dbg.engine) |*e| e else null;
    in.process = st.process;
    in.thread = st.thread;
    in.regs = row.regs;
    in.frames = dbg.stack.rows;
    return in;
}

/// The table of `query` in `ctx`'s tab, its outcome.
fn build(ctx: Context, fr: *Frame, query: []const u8) core.Error!table.Outcome {
    const s = ctx.ui;
    const tables = &fr.debugger.tables;
    const c = try tables.evaluator.scope(s.build_index, inputOf(fr));
    if (tables.evaluator.pending) s.is_animating = true;
    const v = try tables.view(ctx.tab.id);
    const out = try table.build(ctx, c, v, .{ .query = query, .rules = &tables.evaluator.rules, .selected_frame = fr.debugger.stack.selected });
    if (out.text_input) fr.text_edit_mode = true;
    if (out.pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    return out;
}

/// The message where nothing is stopped, or its frames are still looked
/// for; whether there was one.
fn notStopped(ctx: Context, fr: *Frame) core.Error!bool {
    if (fr.debugger.stack.selectedRow() != null) return false;
    if (fr.debugger.stopped != null and !fr.debugger.stack.done) ctx.ui.is_animating = true;
    try text_view.message(ctx, if (fr.debugger.stopped == null) "Nothing is stopped." else "Finding the call stack.");
    return true;
}

pub fn buildWatch(ctx: Context) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    const out = try build(ctx, fr, "query:watches");
    const io = fr.io orelse return;
    if (out.committed == null and out.deleted == null) return;
    const p = try fr.projects.get(io);
    const kept = if (out.committed) |e|
        p.setWatch(io, watchIndex(e.watch, p.settings.debugging.watches.items.len), e.text)
    else
        p.removeWatch(io, @intCast(out.deleted orelse return));
    kept catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The watch is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
}

/// The index in the project's list of a watch row's ID: the new row's
/// is past them.
fn watchIndex(id: u64, len: usize) usize {
    return if (id == collections.new_row_id) len else @intCast(id);
}

pub fn buildLocals(ctx: Context) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    if (try notStopped(ctx, fr)) return;
    _ = try build(ctx, fr, "query:locals");
}

pub fn buildCallStack(ctx: Context) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    if (try notStopped(ctx, fr)) return;
    const out = try build(ctx, fr, "query:call_stack");
    const f = out.chosen_frame orelse return;
    try select(fr, ctx.ui.buildArena(), @intCast(f));
}

/// Selects frame `i`, going to its line where it has one.
pub fn select(fr: *Frame, arena: std.mem.Allocator, i: usize) core.Error!void {
    const stack = &fr.debugger.stack;
    if (i >= stack.rows.len) return;
    stack.selected = i;
    fr.debugger.tables.evaluator.invalidate();
    const p = stack.rows[i].place;
    if (p.line == 0) return;
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:1", .{ p.file, p.line }) });
}

pub fn buildRegisters(ctx: Context) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    if (try notStopped(ctx, fr)) return;
    _ = try build(ctx, fr, "query:registers");
}
