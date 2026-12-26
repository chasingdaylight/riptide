//! The Disassembly view (#256): the code of the stopped process around the
//! selected frame's address, from the page it is in, or from the address
//! the tab's expression gives; source lines and symbols between and after
//! the instructions; the threads, the address breakpoints and the run's
//! end in the margins, a click there putting or taking out an address
//! breakpoint or running to the address; the cursor's address in the bar
//! below, Go To Address's row above. While it has the focus, Step Into and
//! Step Over go by instructions (`prefer_disasm`). Ported from
//! `RD_VIEW_UI_FUNCTION_DEF(disasm)` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools;
//! without its other architectures. Through a debug adapter it is the
//! bytes the adapter reads, without symbols, source lines and the other
//! threads, which are the engine's.

const std = @import("std");
const path_maps = @import("../../../project/path_maps.zig");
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
const spaces = @import("../spaces.zig");
const Engine = @import("../Engine.zig");
const Offers = @import("../Offers.zig");
const Frame = @import("../../Frame.zig");
const watch_views = @import("../watch/views.zig");
const text_view = @import("../../text_view.zig");
const value_hover = @import("../hover/follow.zig");
const project_mod = @import("../../../project/__root__.zig");
const query_bar = @import("../../query_bar.zig");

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
const Context = ui.panels.View.Context;
const debugging = project_mod.debugging;

pub const name = "disasm";

pub const TabState = struct {
    ed: editor.State = .{},
    /// The address last gone to: the selected frame's, plus one.
    followed: u64 = 0,
    /// Go To Address's row, and its text gone to at the next frame.
    query: query_bar.Query = .{},
    accept: bool = false,
    /// Go To Address's address, shown while the run it was given in lasts
    /// (`temp_look_*`), and gone to once it is in view (`goto_vaddr`); 0
    /// for none.
    look_vaddr: u64 = 0,
    look_process: debug.engine.Handle = .{},
    look_gen: u64 = 0,
    goto_vaddr: u64 = 0,
};

/// Go To Address in Disassembly tab `id`: its row opened, or with `expr`,
/// that address gone to.
pub fn gotoAddress(fr: *Frame, id: ui.panels.Panel.Id, expr: []const u8) Allocator.Error!void {
    const st = try fr.panel_frame.states.get(TabState, id);
    st.query.begin(.goto_address, expr);
    st.accept = expr.len != 0;
}

pub fn build(ctx: Context) core.Error!void {
    const fr = watch_views.frameOf(ctx) orelse return;
    if (try watch_views.noMemory(ctx, fr)) return;
    if (try watch_views.notStopped(ctx, fr)) return;
    const s = ctx.ui;
    const a = s.buildArena();
    const d = &fr.debugger;
    const stopped = d.stopped orelse return;
    const dap = d.dap.session;
    const engine: ?*Engine = if (dap != null) null else if (d.engine) |*e| e else return;
    const set = settings.of(ctx.tab);
    const st = try ctx.state(TabState);
    d.disasm.begin(s.build_index);
    const q = &st.query;
    const row_h = if (q.open) s.topPxHeight() else 0;

    {
        _ = try s.push(.focus_active, .on);
        defer _ = s.pop(.focus_active);
        if (s.isFocusActive()) {
            d.prefer_disasm = true;
            fr.text_edit_mode = true;
            // Return accepts in the row
            fr.text_edit_multiline = !q.open or q.contents_focused;
        }
    }

    // the range: the tab's expression's, else from the selected frame's page
    const ev = &d.tables.evaluator;
    const c = try ev.scope(s.build_index, watch_views.inputOf(fr));
    if (ev.pending) s.is_animating = true;
    const frame_vaddr = if (d.stack.selectedRow()) |r| r.vaddr else stopped.vaddr;
    if (dap != null and frame_vaddr == 0 and ctx.tab.expr.len == 0) return text_view.message(ctx, "The debug adapter does not say where the code is.");
    const run_gen = if (engine) |e| e.ctrl.runGen() else if (dap) |ds| ds.stops else 0;
    if (q.open) {
        const outcome = try query_bar.build(s, q, .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = ctx.rect.size().x, .y = row_h } }, fr.fonts.main, fr.fonts.code);
        try Offers.query(fr, s, ctx.tab.id, q);
        try answer(fr, run_gen, c, st, stopped.process, if (st.accept) .accepted else outcome);
    }
    const looking = st.look_vaddr != 0 and st.look_gen == run_gen and st.look_process.eql(stopped.process);
    const range: Range = if (ctx.tab.expr.len == 0) layout.around(if (looking) st.look_vaddr else frame_vaddr, set.size) else blk: {
        const r = try memory_view.viewRange(c, ctx.tab.expr, set.size);
        if (r.min == memory_view.whole.min and r.max == memory_view.whole.max) {
            return text_view.message(ctx, try a.print("Could not evaluate \"{s}\".", .{ctx.tab.expr}));
        }
        break :blk .{ .min = r.min, .max = r.max };
    };

    const code = try spaces.slice(engine, if (dap) |ds| &ds.memory else null, a, stopped.process, range.min, range.max);
    watch_views.askWanted(fr, s);
    // the adapter's answer draws a frame by itself
    if (code.stale and engine != null) s.is_animating = true;
    const bytes = if (engine == null) spaces.readable(code) else code.data;
    if (bytes.len == 0) {
        if (engine != null) s.is_animating = true;
        return text_view.message(ctx, if (engine != null or code.stale) "Reading the code." else "No code here.");
    }
    const mod = if (engine) |e| try place_mod.moduleOf(e, a, stopped.process, range.min) else null;
    var access: ?artifact.Access = if (engine) |e| .init(e.ctrl.gpa) else null;
    defer if (access) |*x| if (engine) |e| x.close(e.ctrl.io);
    var rdi: ?*const rstd.rdi.Parsed = null;
    if (engine) |e| if (access) |*x| if (mod) |m| if (!m.key.isZero()) {
        rdi = try e.di.rdiFromKey(x, m.key, true, 0);
    };
    // made again without its source lines until the debug info is there
    if (mod) |m| if (rdi == null and !m.key.isZero()) {
        s.is_animating = true;
    };
    var files: sources.Files = .{ .io = fr.io, .arena = a };
    const info = try d.disasm.cache.get(bytes, .{
        .vaddr = range.min,
        .arch = if (dap) |ds| ds.arch else if (engine) |e| e.ctrl.archOf(stopped.process) else .x64,
        .style_flags = set.style(),
        .syntax = set.syntax,
        .base_vaddr = if (mod) |m| m.base else 0,
        .rdi = rdi,
        .namer = if (engine) |e| if (mod) |m| e.ctrl.modules.namer(m.handle) else null else null,
    }, files.sources());
    if (info.lines.len == 0) return text_view.message(ctx, "No code here.");
    const got = try d.disasm.tab(ctx.tab.id, info);
    const buf = &got.entry.buf;

    // the view follows the selected frame, and goes back to it when the text is made again
    if (ctx.tab.expr.len == 0 and !looking and (st.followed != frame_vaddr +% 1 or got.made)) {
        if (layout.lineOf(info, range, frame_vaddr)) |line| st.ed.goto_line = line + 1;
        st.followed = frame_vaddr +% 1;
    }
    if (st.goto_vaddr != 0) if (layout.lineOf(info, range, st.goto_vaddr)) |line| {
        st.ed.goto_line = line + 1;
        st.goto_vaddr = 0;
    };

    const main_size = s.top(.font_size);
    const dim = ctx.rect.size();
    const bar_h = main_size * 2;
    const shown = try layout.marks(a, info, range, try marksOf(fr, engine, a, c, stopped.process, frame_vaddr, range.min));
    _ = try s.setNextRect(.{ .min = .{ .x = 0, .y = row_h }, .max = .{ .x = dim.x, .y = @max(row_h, dim.y - bar_h) } });
    const area = try s.buildBoxFromKey(0, .zero);
    {
        _ = try s.push(.parent, area);
        defer _ = s.pop(.parent);
        const params: editor.Params = .{
            .font = fr.fonts.code,
            .font_size = main_size,
            .line_numbers = set.show_line_numbers,
            .line_labels = try labelsOf(a, info),
            .read_only = true,
            .debug_marks = shown,
        };
        // the code has the keyboard unless the row does
        const code_focus: core.FocusKind = if (q.open and !q.contents_focused) .off else .none;
        _ = try s.push(.focus_hot, code_focus);
        defer _ = s.pop(.focus_hot);
        _ = try s.push(.focus_active, code_focus);
        defer _ = s.pop(.focus_active);
        const r = try editor.build(s, buf, &st.ed, .{ .x = dim.x, .y = @max(0, dim.y - bar_h - row_h) }, params, try a.print("disasm_{d}", .{ctx.tab.id}));
        if (r.margin_click) |click| try clicked(fr, a, click, shown, info, range);
        try value_hover.followIn(fr, s, buf, .disasm_x64_intel, r.hover);
        if (r.font_step != 0) {
            const tab = ctx.tree.tabFromId(ctx.tab.id) orelse return;
            try ui.panels.View.setFontSize(ctx.tree, tab, main_size + @as(f32, @floatFromInt(r.font_step)));
        }
        if (r.pressed) {
            q.contents_focused = true;
            try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
        }
    }
    try bottomBar(s, fr, buf, info, range, if (mod) |m| m.name else if (d.stack.selectedRow()) |r| r.place.module else "", .{ .min = .{ .x = 0, .y = dim.y - bar_h }, .max = dim });
}

/// Go To Address's row answered: the address its text evaluates to shown
/// and gone to, as the reference's Disassembly view does with
/// `RD_CmdKind_GoToAddress`.
fn answer(fr: *Frame, run_gen: u64, c: *eval.Ctx, st: *TabState, process: debug.engine.Handle, outcome: query_bar.Outcome) core.Error!void {
    st.accept = false;
    switch (outcome) {
        .none, .changed => {},
        .canceled => st.query.close(),
        .accepted => {
            st.query.close();
            const v = try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromString(c, st.query.text()));
            if (v.msgs.max_kind != .null or v.value.int == 0) return fr.setStatus("The address could not be evaluated.");
            st.look_vaddr = v.value.int;
            st.look_process = process;
            st.look_gen = run_gen;
            st.goto_vaddr = v.value.int;
        },
    }
}

/// Each line's source line number, 0 for an instruction's, for the gutter
/// (not the reference's, whose gutter numbers the rows).
fn labelsOf(a: Allocator, info: *const Info) Allocator.Error![]const u32 {
    const out = try a.alloc(u32, info.lines.len);
    for (out, info.lines) |*o, l| o.* = l.src_line;
    return out;
}

/// The threads of `process`, the selected one at its selected frame, and
/// the breakpoints in the module at `at` and the run's end, for the
/// margins; without an engine, the selected thread and the address
/// breakpoints. Line breakpoints are not the reference's, whose margin shows
/// address ones only.
fn marksOf(fr: *Frame, engine: ?*Engine, a: Allocator, c: *eval.Ctx, process: debug.engine.Handle, frame_vaddr: u64, at: u64) !layout.Marks {
    const d = &fr.debugger;
    const s = d.stopped orelse return .{};
    var threads: std.ArrayList(layout.Thread) = .empty;
    const unwound = if (d.stack.selectedRow()) |r| r.unwind_count != 0 else false;
    try threads.append(a, .{ .vaddr = frame_vaddr, .id = margins.threadId(s.thread), .selected = true, .bad = margins.badStop(d), .unwound = unwound });
    if (engine) |e| {
        const list = blk: {
            const store = e.ctrl.lockEntities();
            defer e.ctrl.unlockEntities();
            break :blk try snapshot.entitiesOf(a, store);
        };
        for (list) |t| {
            if (t.schema != .thread or t.handle.eql(s.thread) or !t.process.eql(process)) continue;
            try threads.append(a, .{ .vaddr = (try e.ctrl.regBlock(t.handle)).rip, .id = margins.threadId(t.handle) });
        }
    }
    var bps: std.ArrayList(layout.Breakpoint) = .empty;
    if (fr.projects.current) |*p| for (p.settings.debugging.breakpoints.items, 0..) |b, i| {
        if (b.line != 0 and b.file.len != 0) {
            const e = engine orelse continue;
            const path = try debugging.absolute(a, p.root, b.file);
            for (try path_maps.sources(a, e.maps.list, path)) |f| for (try debug.engine.resolve.lineAddresses(e.ctrl, a, process, at, f, b.line)) |v| {
                try bps.append(a, .{ .vaddr = v, .id = i + 1, .disabled = !b.enabled });
            };
            continue;
        }
        if (b.address.len == 0) continue;
        const r = try memory_view.viewRange(c, b.address, 1);
        if (r.min == memory_view.whole.min and r.max == memory_view.whole.max) continue;
        try bps.append(a, .{ .vaddr = r.min, .id = i + 1, .disabled = !b.enabled });
    };
    return .{ .threads = threads.items, .breakpoints = bps.items, .run_to = d.run_to_vaddr };
}

/// A click in the margins: on an empty row of the catchall margin, or an
/// address breakpoint, toggles an address breakpoint at the line's
/// address; on a line breakpoint, takes it out; with Shift on a
/// breakpoint, turns it off or on; on an empty row of the
/// priority margin, runs to the address; on another thread, selects it.
fn clicked(fr: *Frame, a: Allocator, click: Click, shown: []const Mark, info: *const Info, range: Range) Allocator.Error!void {
    if (click.mark) |i| {
        if (i >= shown.len) return;
        const m = shown[i];
        switch (m.kind) {
            .breakpoint => {
                if (click.shift) return margins.enable(fr, m.id, m.disabled);
                if (try removeLine(fr, m.id)) return;
            },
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
        if (d.dap.session) |ds| if (!ds.caps.instruction_breakpoints) return fr.setStatus("The debug adapter does not run to an address");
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

/// Takes out breakpoint `id` (its number from 1) where it is a line's;
/// whether it was.
fn removeLine(fr: *Frame, id: u64) Allocator.Error!bool {
    const io = fr.io orelse return false;
    const p = if (fr.projects.current) |*p| p else return false;
    const bps = p.settings.debugging.breakpoints.items;
    if (id == 0 or id > bps.len or bps[@intCast(id - 1)].line == 0) return false;
    p.removeEntry(io, .breakpoint, @intCast(id - 1)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
    };
    fr.debugger.tables.evaluator.invalidate();
    fr.setStatus("Breakpoint taken out");
    return true;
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
