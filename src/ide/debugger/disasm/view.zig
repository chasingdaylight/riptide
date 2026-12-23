//! The Disassembly view (#256): the code of the stopped process around the
//! selected frame's address, from the page it is in, or from the address
//! the tab's expression gives; source lines and symbols between and after
//! the instructions; the threads, the address breakpoints and the run's
//! end in the margins, a click there putting or taking out an address
//! breakpoint or running to the address; the cursor's address in the bar
//! below. While it has the focus, Step Into and Step Over go by
//! instructions (`prefer_disasm`). Ported from
//! `RD_VIEW_UI_FUNCTION_DEF(disasm)` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools;
//! without its Go To Address and its other architectures.
// cspell:ignore vaddr dasm

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../../debug/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const layout = @import("layout.zig");
const margins = @import("../margins.zig");
const memory_view = @import("../memory/view.zig");
const place_mod = @import("../place.zig");
const settings = @import("settings.zig");
const snapshot = @import("../snapshot.zig");
const sources = @import("sources.zig");
const Engine = @import("../Engine.zig");
const Frame = @import("../../Frame.zig");
const watch_views = @import("../watch/views.zig");
const text_view = @import("../../text_view.zig");
const value_hover = @import("../hover/follow.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Click = ui.editor.debug_margins.Click;
const Info = debug.disasm.text.Info;
const Mark = ui.editor.debug_margins.Mark;
const Range = layout.Range;
const artifact = rstd.artifact;
const core = ui.core;
const editor = ui.editor;
const flag = core.box_flag;
const memory = debug.engine.memory;
const Context = ui.panels.View.Context;

pub const name = "disasm";

const TabState = struct {
    ed: editor.State = .{},
    /// The address last gone to: the selected frame's, plus one.
    followed: u64 = 0,
};

pub fn build(ctx: Context) core.Error!void {
    const fr = watch_views.frameOf(ctx) orelse return;
    if (try watch_views.notStopped(ctx, fr)) return;
    const s = ctx.ui;
    const a = s.buildArena();
    const d = &fr.debugger;
    const stopped = d.stopped orelse return;
    const e = if (d.engine) |*e| e else return;
    const set = settings.of(ctx.tab);
    const st = try ctx.state(TabState);
    d.disasm.begin(s.build_index);

    {
        _ = try s.push(.focus_active, .on);
        defer _ = s.pop(.focus_active);
        if (s.isFocusActive()) {
            d.prefer_disasm = true;
            fr.text_edit_mode = true;
            fr.text_edit_multiline = true;
        }
    }

    // the range: the tab's expression's, else from the selected frame's page
    const ev = &d.tables.evaluator;
    const c = try ev.scope(s.build_index, watch_views.inputOf(fr));
    if (ev.pending) s.is_animating = true;
    const frame_vaddr = if (d.stack.selectedRow()) |r| r.vaddr else stopped.vaddr;
    const range: Range = if (ctx.tab.expr.len == 0) layout.around(frame_vaddr, set.size) else blk: {
        const r = try memory_view.viewRange(c, ctx.tab.expr, set.size);
        if (r.min == memory_view.whole.min and r.max == memory_view.whole.max) {
            return text_view.message(ctx, try a.print("Could not evaluate \"{s}\".", .{ctx.tab.expr}));
        }
        break :blk .{ .min = r.min, .max = r.max };
    };

    const code = try memory.slice(e.ctrl, a, stopped.process, range.min, range.max, false, 0);
    if (code.stale) s.is_animating = true;
    if (code.data.len == 0) {
        s.is_animating = true;
        return text_view.message(ctx, "Reading the code.");
    }
    const mod = try place_mod.moduleOf(e, a, stopped.process, range.min);
    var access: artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const rdi = if (mod) |m| if (m.key.isZero()) null else try e.di.rdiFromKey(&access, m.key, true, 0) else null;
    // made again without its source lines until the debug info is there
    if (mod) |m| if (rdi == null and !m.key.isZero()) {
        s.is_animating = true;
    };
    var files: sources.Files = .{ .io = fr.io, .arena = a };
    const info = try d.disasm.cache.get(code.data, .{
        .vaddr = range.min,
        .style_flags = set.style(),
        .syntax = set.syntax,
        .base_vaddr = if (mod) |m| m.base else 0,
        .rdi = rdi,
    }, files.sources());
    if (info.lines.len == 0) return text_view.message(ctx, "No code here.");
    const got = try d.disasm.tab(ctx.tab.id, info);
    const buf = &got.entry.buf;

    // the view follows the selected frame, and goes back to it when the text is made again
    if (ctx.tab.expr.len == 0 and (st.followed != frame_vaddr +% 1 or got.made)) {
        if (layout.lineOf(info, range, frame_vaddr)) |line| st.ed.goto_line = line + 1;
        st.followed = frame_vaddr +% 1;
    }

    const main_size = s.top(.font_size);
    const dim = ctx.rect.size();
    const bar_h = main_size * 2;
    const shown = try layout.marks(a, info, range, try marksOf(fr, e, a, c, stopped.process, frame_vaddr));
    _ = try s.setNextRect(.{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = dim.x, .y = @max(0, dim.y - bar_h) } });
    const area = try s.buildBoxFromKey(0, .zero);
    {
        _ = try s.push(.parent, area);
        defer _ = s.pop(.parent);
        const params: editor.Params = .{
            .font = fr.fonts.code,
            .font_size = main_size,
            .line_numbers = set.show_line_numbers,
            .read_only = true,
            .debug_marks = shown,
        };
        const r = try editor.build(s, buf, &st.ed, .{ .x = dim.x, .y = @max(0, dim.y - bar_h) }, params, try a.print("disasm_{d}", .{ctx.tab.id}));
        if (r.margin_click) |click| try clicked(fr, a, click, shown, info, range);
        try value_hover.followIn(fr, s, buf, .disasm_x64_intel, r.hover);
        if (r.font_step != 0) {
            const tab = ctx.tree.tabFromId(ctx.tab.id) orelse return;
            try ui.panels.View.setFontSize(ctx.tree, tab, main_size + @as(f32, @floatFromInt(r.font_step)));
        }
        if (r.pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    }
    try bottomBar(s, fr, buf, info, range, if (mod) |m| m.name else "", .{ .min = .{ .x = 0, .y = dim.y - bar_h }, .max = dim });
}

/// The threads of `process`, the selected one at its selected frame, and
/// the address breakpoints and the run's end, for the margins.
fn marksOf(fr: *Frame, e: *Engine, a: Allocator, c: *eval.Ctx, process: debug.engine.Handle, frame_vaddr: u64) !layout.Marks {
    const d = &fr.debugger;
    const s = d.stopped orelse return .{};
    var threads: std.ArrayList(layout.Thread) = .empty;
    const unwound = if (d.stack.selectedRow()) |r| r.unwind_count != 0 else false;
    try threads.append(a, .{ .vaddr = frame_vaddr, .id = margins.threadId(s.thread), .selected = true, .bad = margins.badStop(d), .unwound = unwound });
    const list = blk: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        break :blk try snapshot.entitiesOf(a, store);
    };
    for (list) |t| {
        if (t.schema != .thread or t.handle.eql(s.thread) or !t.process.eql(process)) continue;
        try threads.append(a, .{ .vaddr = (try e.ctrl.regBlock(t.handle)).rip, .id = margins.threadId(t.handle) });
    }
    var bps: std.ArrayList(layout.Breakpoint) = .empty;
    if (fr.projects.current) |*p| for (p.settings.debugging.breakpoints.items, 0..) |b, i| {
        if (b.address.len == 0) continue;
        const r = try memory_view.viewRange(c, b.address, 1);
        if (r.min == memory_view.whole.min and r.max == memory_view.whole.max) continue;
        try bps.append(a, .{ .vaddr = r.min, .id = i + 1, .disabled = !b.enabled });
    };
    return .{ .threads = threads.items, .breakpoints = bps.items, .run_to = d.run_to_vaddr };
}

/// A click in the margins: on an empty row of the catchall margin, or a
/// breakpoint, toggles an address breakpoint at the line's address; with
/// Shift on a breakpoint, turns it off or on; on an empty row of the
/// priority margin, runs to the address; on another thread, selects it.
fn clicked(fr: *Frame, a: Allocator, click: Click, shown: []const Mark, info: *const Info, range: Range) Allocator.Error!void {
    if (click.mark) |i| {
        if (i >= shown.len) return;
        const m = shown[i];
        switch (m.kind) {
            .breakpoint => if (click.shift) return margins.enable(fr, m.id, m.disabled),
            .thread => {
                if (!m.selected) try margins.selectThread(fr, margins.handleOf(m.id));
                return;
            },
            .run_to => return,
        }
    }
    const vaddr = layout.vaddrOf(info, range, click.line);
    const d = &fr.debugger;
    if (click.priority) {
        d.setRunToAddress(vaddr);
        try d.push(.run);
        return fr.setStatus(try a.print("Running to 0x{x}", .{vaddr}));
    }
    const io = fr.io orelse return;
    const p = try fr.projects.get(io);
    const put = p.toggleAddressBreakpoint(io, try a.print("0x{x}", .{vaddr})) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => return fr.setStatus("The breakpoint is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
    fr.setStatus(try a.print("{s} 0x{x}", .{ if (put) "Breakpoint at" else "No breakpoint at", vaddr }));
}

/// The bar below the code: the module, the cursor's address, line and
/// column.
fn bottomBar(s: *core.State, fr: *Frame, buf: *const rstd.text.Buffer, info: *const Info, range: Range, module: []const u8, rect: Bounds) core.Error!void {
    const cursor = buf.primarySelection().cursor;
    const p = buf.pointOf(cursor);
    _ = try s.setNextRect(rect);
    _ = try s.setNext(.flags, flag.draw_background);
    _ = try s.setNext(.child_layout_axis, .x);
    _ = try s.rowBegin();
    defer _ = s.rowEnd();
    _ = try s.push(.text_alignment, .center);
    defer _ = s.pop(.text_alignment);
    _ = try s.push(.pref_width, .textDim(10, 1));
    defer _ = s.pop(.pref_width);
    _ = try s.pushTag("weak");
    defer _ = s.popTag();
    _ = try s.push(.font, fr.fonts.code);
    defer _ = s.pop(.font);
    if (module.len != 0) {
        _ = try ui.widgets.label(s, module);
        _ = try s.spacer(s.em(1.5, 1));
    }
    const vaddr = if (p.row < info.lines.len) layout.vaddrOf(info, range, p.row) else 0;
    const line_start = buf.lineStart(p.row);
    _ = try ui.widgets.label(s, try s.buildArena().print("Address: 0x{x}, Line: {d}, Column: {d}", .{ vaddr, p.row + 1, 1 + cursor - line_start }));
    _ = try s.spacer(.pct(1, 0));
    _ = try ui.widgets.label(s, "(read only)");
    _ = try ui.widgets.label(s, "bin");
}
