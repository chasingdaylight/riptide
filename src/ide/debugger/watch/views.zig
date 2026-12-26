//! The views of watch tables (#251, #254): Watch, the project's
//! expressions, edited in place; Locals, the selected frame's; Call Stack,
//! the stopped thread's frames, a click or Return on one selecting it and
//! going to its line; Registers, the selected frame's; Threads, Processes
//! and Modules, the engine's, a thread's row selecting it; Breakpoints and
//! Targets, the project's, each with its switch and its text fields
//! edited in place, and File Path Maps, the user's and the project's
//! (#731); Globals, Thread Locals, Types and Procedures, the
//! debug info's (#258). Each has a query row that filters its rows
//! (`filter.zig`). After the views of those
//! names of the RAD Debugger (`RD_WatchTabFastPathTable` of
//! `src/raddbg/raddbg.mdesk`, `rd_view_ui` of `src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const debug = @import("../../../debug/__root__.zig");
const project = @import("../../../project/__root__.zig");
const file_tabs = @import("../../file_tabs.zig");
const query_bar = @import("../../query_bar.zig");
const text_view = @import("../../text_view.zig");
const Frame = @import("../../Frame.zig");
const Evaluator = @import("../Evaluator.zig");
const collections = @import("../collections.zig");
const cells = @import("cells.zig");
const commit_value = @import("../commit_value.zig");
const filter = @import("filter.zig");
const frames = @import("../frames.zig");
const go_to = @import("../memory/go_to.zig");
const path_map_commands = @import("../path_map_commands.zig");
const schemas = @import("../schemas.zig");
const snapshot = @import("../snapshot.zig");
const table = @import("table.zig");

const core = ui.core;
const Context = ui.panels.View.Context;

pub const watch_name = "watch";
pub const locals_name = "locals";
pub const call_stack_name = "call_stack";
pub const registers_name = "registers";
pub const threads_name = "threads";
pub const processes_name = "processes";
pub const modules_name = "modules";
pub const breakpoints_name = "breakpoints";
pub const targets_name = "targets";
pub const file_path_maps_name = "file_path_maps";
pub const globals_name = "globals";
pub const thread_locals_name = "thread_locals";
pub const types_name = "types";
pub const procedures_name = "procedures";

/// The views that are watch tables, whose query row filters them.
const table_names = [_][]const u8{ watch_name, locals_name, call_stack_name, registers_name, threads_name, processes_name, modules_name, breakpoints_name, targets_name, file_path_maps_name, globals_name, thread_locals_name, types_name, procedures_name };

pub fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

/// What the evaluator is made for this frame: the stopped thread at the
/// frame selected, and the project's watches.
pub fn inputOf(fr: *Frame) Evaluator.Input {
    const dbg = &fr.debugger;
    var in: Evaluator.Input = .{ .entity_engine = if (dbg.engine) |*e| e else null, .entities = dbg.entities };
    if (fr.projects.current) |*p| {
        const d = &p.settings.debugging;
        in.watches = d.watches.items;
        in.type_views[1] = d.type_views.items;
        in.stl_type_views = d.stl_type_views;
        in.entries = .{ .breakpoints = d.breakpoints.items, .targets = d.targets.items, .project_path_maps = d.path_maps.items };
    }
    in.type_views[0] = fr.user_debugging.type_views;
    in.entries.user_path_maps = fr.user_path_maps.list.items;
    if (dbg.last_stop) |ls| if (ls.cause == .user_breakpoint) {
        in.stop_breakpoint = ls.u64_code;
    };
    // a debug adapter's values, and the lists of its session
    if (dbg.dap.session) |s| {
        in.entity_engine = null;
        in.dap = &s.values;
        in.dap_arch = s.arch;
        in.dap_memory = &s.memory;
    }
    const st = dbg.stopped orelse return in;
    const row = dbg.stack.selectedRow() orelse return in;
    if (in.dap != null) {
        in.process = st.process;
        in.thread = st.thread;
        in.frames = dbg.stack.rows;
        return in;
    }
    in.engine = if (dbg.engine) |*e| e else null;
    in.process = st.process;
    in.thread = st.thread;
    if (dbg.last_stop) |ls| if (ls.entity.eql(st.thread)) {
        in.thrown = ls.thrown;
    };
    in.returned = returnedAt(fr, row);
    in.regs = row.regs;
    in.cfa = row.cfa;
    in.infer = fr.infer_parameters;
    in.callers = dbg.stack.rows[dbg.stack.selected..];
    in.frames = dbg.stack.rows;
    return in;
}

/// What the function the stopped thread was stepped out of returned, for its
/// own frame `row` or one inlined there: the registers of the others are not
/// those it left.
pub fn returnedAt(fr: *const Frame, row: *const frames.Row) ?debug.engine.returned.Returned {
    const r = fr.debugger.returned orelse return null;
    const st = fr.debugger.stopped orelse return null;
    return if (r.thread.eql(st.thread) and row.unwind_count == 0) r else null;
}

/// Whether the tabs of the view `view` keep a table.
pub fn isTable(view: []const u8) bool {
    for (table_names) |n| if (std.mem.eql(u8, view, n)) return true;
    return false;
}

/// The query row of tab `id`, or of the focused panel's for 0, if it is a
/// watch table's.
fn filterOf(fr: *Frame, id: u64) std.mem.Allocator.Error!?*filter.State {
    const t = (if (id != 0) fr.tree.tabFromId(id) else fr.tree.focused.selected_tab) orelse return null;
    return if (isTable(t.view)) &(try fr.panel_frame.states.get(table.TabState, t.id)).filter else null;
}

/// Opens or closes the query row of tab `id`, as `filterOf`.
pub fn openFilter(fr: *Frame, id: u64) std.mem.Allocator.Error!void {
    filter.open(try filterOf(fr, id) orelse return);
}

/// Asks for the text of the command `kind` in the query row of tab `id`,
/// as `filterOf`, else in a text tab's.
pub fn openQuery(fr: *Frame, id: u64, kind: query_bar.Kind) std.mem.Allocator.Error!void {
    const st = try filterOf(fr, id) orelse return file_tabs.openQuery(fr, id, kind);
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    st.query.begin(kind, if (kind.startsInFolder()) file_tabs.folder(fr, &buf) else "");
}

/// The table of `query` in `ctx`'s tab, below its query row, its outcome.
fn build(ctx: Context, fr: *Frame, query: []const u8) core.Error!table.Outcome {
    const s = ctx.ui;
    const tables = &fr.debugger.tables;
    const c = try tables.evaluator.scope(s.build_index, inputOf(fr));
    if (tables.evaluator.pending) s.is_animating = true;
    const v = try tables.view(ctx.tab.id);
    const fs = &(try ctx.state(table.TabState)).filter;
    var below = ctx;
    below.rect.min.y += try filter.build(ctx, fr, fs);
    const out = try table.build(below, c, v, .{ .query = query, .rules = &tables.evaluator.rules, .rich_hover = &fr.debugger.rich_hover, .offers = &tables.offers, .selected_frame = fr.debugger.stack.selected, .filter = fs.text() });
    if (out.text_input) fr.text_edit_mode = true;
    askWanted(fr, s);
    if (out.pressed) {
        fs.query.contents_focused = true;
        try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    }
    try take(fr, c, s.buildArena(), out);
    return out;
}

/// The next frame asks a debug adapter for the values and the memory the
/// views want.
pub fn askWanted(fr: *Frame, s: *core.State) void {
    const ds = fr.debugger.dap.session orelse return;
    if (ds.values.wanted.items.len != 0 or ds.memory.waiting()) s.is_animating = true;
}

/// What a table's rows did, done: to the debugger's own entries, and a
/// value cell's edit written to the debuggee.
pub fn take(fr: *Frame, c: *eval.Ctx, a: std.mem.Allocator, out: table.Outcome) core.Error!void {
    try apply(fr, a, out);
    if (out.chosen_frame) |i| if (out.chosen_frame_thread) |h| try selectOf(fr, a, h, @intCast(i));
    try commitValue(fr, c, a, out);
}

/// Selects thread `h` and its frame `i`, going to the frame's line once its
/// call stack is found.
fn selectOf(fr: *Frame, a: std.mem.Allocator, h: debug.engine.Handle, i: usize) core.Error!void {
    const d = &fr.debugger;
    const st = d.stopped orelse return;
    if (st.thread.eql(h)) return select(fr, a, i);
    const e = snapshot.entityOf(d.tables.evaluator.entities, h) orelse return;
    try d.selectThread(h, e.process);
    d.stack.selected = i;
    d.place_frame = true;
}

/// What any table's rows did to the debugger's own entries: a thread
/// selected, a switch flipped, a breakpoint or target deleted; and the
/// commands on a value right-clicked listed.
fn apply(fr: *Frame, a: std.mem.Allocator, out: table.Outcome) core.Error!void {
    const d = &fr.debugger;
    if (out.command) |k| try fr.queue.push(@tagName(k), .{});
    if (out.launch) |l| {
        var buf: [20]u8 = undefined;
        const n = std.mem.print(&buf, "{d}", .{l.target + 1}) catch unreachable;
        try fr.queue.push(if (l.into) "launch_and_step_into" else "launch_and_run", .{ .string = n });
    }
    if (out.map_source_of) |i| try fr.queue.push("map_source_folder", .{ .string = try a.print("{d}", .{i + 1}) });
    if (out.eval_menu) |k| fr.lister.openWith(go_to.commands_tag, false, k);
    const ev = &d.tables.evaluator;
    if (out.chosen_thread) |h| if (snapshot.entityOf(ev.entities, h)) |e| try d.selectThread(h, e.process);
    if (out.toggled) |t| {
        if (t.space.kind == Evaluator.space_kind.meta_ctrl_entity) {
            // a process's threads, or the thread
            const h = snapshot.handleOfSpace(t.space);
            for (ev.entities) |e| {
                if (e.schema != .thread) continue;
                if (e.handle.eql(h) or e.process.eql(h)) try d.freeze(e.handle, !t.on);
            }
        } else if (snapshot.cfgOfSpace(t.space)) |ref| {
            const n = t.space.u64s[1];
            if (n == schemas.num(ref.schema, "enabled")) try changeEntry(fr, a, ref, t.on) else try setField(fr, a, ref, n, if (t.on) "1" else "0");
        }
        ev.invalidate();
    }
    if (out.deleted_cfg) |ref| {
        try changeEntry(fr, a, ref, null);
        ev.invalidate();
    }
    if (out.committed) |e| if (e.watch == null and e.value.space.kind == Evaluator.space_kind.meta_cfg) {
        if (snapshot.cfgOfSpace(e.value.space)) |ref| try setField(fr, a, ref, e.value.space.u64s[1], e.text);
        ev.invalidate();
    } else if (e.watch == null and cells.isDebugInfoPath(e.value.space)) {
        try chooseDebugInfo(fr, a, e.value.space, e.text);
        ev.invalidate();
    };
}

/// The debug info of the module of `space` is the file `text` names (#877);
/// one that is not there is refused.
fn chooseDebugInfo(fr: *Frame, a: std.mem.Allocator, space: eval.core.Space, text: []const u8) core.Error!void {
    const io = fr.io orelse return;
    const path = std.mem.trim(u8, text, " \t\"");
    if (path.len == 0) return;
    std.Io.Dir.cwd().access(io, path, .{}) catch return fr.setStatus(try a.print("{s} is not there", .{path}));
    if (fr.debugger.running or fr.debugger.stopped == null) return fr.setStatus("A module's debug info is chosen while the program is stopped");
    try fr.debugger.setModuleDebugInfoPath(snapshot.handleOfSpace(space), path);
}

/// A value cell's edit written to the debuggee (`rd_commit_eval_value_string`
/// where a cell's edit is complete); what cannot be says so.
fn commitValue(fr: *Frame, c: *eval.Ctx, a: std.mem.Allocator, out: table.Outcome) core.Error!void {
    const e = out.committed orelse return;
    if (e.watch != null) return;
    const k = e.value.space.kind;
    if (k == Evaluator.space_kind.meta_dap) {
        const ds = fr.debugger.dap.session orelse return;
        if (!try ds.setValue(@intCast(e.value.space.u64s[0]), e.text)) fr.setStatus("Could not commit value successfully.");
        return;
    }
    if (k != Evaluator.space_kind.memory and k != Evaluator.space_kind.registers) return;
    if (!try commit_value.commit(c, a, e.value, e.text)) fr.setStatus("Could not commit value successfully.");
    fr.debugger.tables.evaluator.invalidate();
}

/// Member `member` of the entry `ref` given `text`, as
/// `rd_commit_eval_value_string` writes a settings entry's value.
fn setField(fr: *Frame, a: std.mem.Allocator, ref: snapshot.CfgRef, member: u64, text: []const u8) core.Error!void {
    const io = fr.io orelse return;
    const m = schemas.member(ref.schema, member) orelse return;
    if (ref.schema == .file_path_map) return path_map_commands.setField(fr, ref.index, m.name, text, a);
    const entry = entryOf(ref) orelse return;
    const p = try fr.projects.get(io);
    p.setEntryField(io, entry, ref.index, m.name, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
    };
}

fn entryOf(ref: snapshot.CfgRef) ?project.debugging.Entry {
    return switch (ref.schema) {
        .breakpoint => .breakpoint,
        .target => .target,
        else => null,
    };
}

/// Breakpoint or target `ref` enabled or disabled, or an entry taken out
/// where `on` is null, in the settings it is in.
fn changeEntry(fr: *Frame, a: std.mem.Allocator, ref: snapshot.CfgRef, on: ?bool) core.Error!void {
    if (ref.schema == .file_path_map) return if (on == null) path_map_commands.remove(fr, ref.index, a);
    const io = fr.io orelse return;
    const p = try fr.projects.get(io);
    const entry = entryOf(ref) orelse return;
    const kept = if (on) |o| p.setEntryEnabled(io, entry, ref.index, o) else p.removeEntry(io, entry, ref.index);
    kept catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
    };
}

/// The message of a view a debug adapter does not fill; whether there was
/// one.
pub fn notByAdapter(ctx: Context, fr: *Frame) core.Error!bool {
    if (fr.debugger.dap.session == null) return false;
    try text_view.message(ctx, "Not available with a debug adapter.");
    return true;
}

/// `notByAdapter`, of a view of memory: where the adapter reads none.
pub fn noMemory(ctx: Context, fr: *Frame) core.Error!bool {
    const ds = fr.debugger.dap.session orelse return false;
    if (ds.state == .starting or ds.caps.read_memory) return false;
    try text_view.message(ctx, "The debug adapter does not read memory.");
    return true;
}

/// The message where nothing is stopped, or its frames are still looked
/// for; whether there was one.
pub fn notStopped(ctx: Context, fr: *Frame) core.Error!bool {
    if (fr.debugger.stack.selectedRow() != null) return false;
    if (fr.debugger.dap.session == null and fr.debugger.stopped != null and !fr.debugger.stack.done) ctx.ui.is_animating = true;
    try text_view.message(ctx, if (fr.debugger.stopped == null or fr.debugger.running) "Nothing is stopped." else "Finding the call stack.");
    return true;
}

/// The query row of a table's tab that shows a message in the table's place,
/// as a command may ask for its text there.
fn queryRow(ctx: Context, fr: *Frame) core.Error!void {
    _ = try filter.build(ctx, fr, &(try ctx.state(table.TabState)).filter);
}

/// `notStopped`, of a table, its query row above the message.
fn noTable(ctx: Context, fr: *Frame) core.Error!bool {
    if (fr.debugger.stack.selectedRow() != null) return false;
    try queryRow(ctx, fr);
    return notStopped(ctx, fr);
}

pub fn buildWatch(ctx: Context) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    const out = try build(ctx, fr, "query:watches");
    const io = fr.io orelse return;
    const watch: ?table.Committed = if (out.committed) |e| (if (e.watch != null) e else null) else null;
    if (watch == null and out.deleted == null) return;
    const p = try fr.projects.get(io);
    const kept = if (watch) |e|
        p.setWatch(io, watchIndex(e.watch orelse return, p.settings.debugging.watches.items.len), e.text)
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
    if (try noTable(ctx, fr)) return;
    _ = try build(ctx, fr, "query:locals");
}

pub fn buildCallStack(ctx: Context) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    if (try noTable(ctx, fr)) return;
    const out = try build(ctx, fr, "query:call_stack");
    const f = out.chosen_frame orelse return;
    try select(fr, ctx.ui.buildArena(), @intCast(f));
}

/// Selects frame `i`, going to its line where it has one.
pub fn select(fr: *Frame, arena: std.mem.Allocator, i: usize) std.mem.Allocator.Error!void {
    const stack = &fr.debugger.stack;
    if (i >= stack.rows.len) return;
    stack.selected = i;
    fr.debugger.tables.evaluator.invalidate();
    const p = stack.rows[i].place;
    if (p.line == 0) return;
    const line = try fr.debugger.lines.toNow(fr, p.file, p.line);
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:1", .{ p.file, line }) });
}

pub fn buildRegisters(ctx: Context) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    if (try noTable(ctx, fr)) return;
    _ = try build(ctx, fr, "query:registers");
}

/// The table of `query`, running or not.
fn buildList(ctx: Context, query: []const u8) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    _ = try build(ctx, fr, query);
}

pub fn buildThreads(ctx: Context) core.Error!void {
    try buildList(ctx, "query:threads");
}

pub fn buildProcesses(ctx: Context) core.Error!void {
    try buildList(ctx, "query:processes");
}

pub fn buildModules(ctx: Context) core.Error!void {
    try buildList(ctx, "query:modules");
}

pub fn buildBreakpoints(ctx: Context) core.Error!void {
    try buildList(ctx, "query:breakpoints");
}

pub fn buildTargets(ctx: Context) core.Error!void {
    try buildList(ctx, "query:targets");
}

pub fn buildFilePathMaps(ctx: Context) core.Error!void {
    try buildList(ctx, "query:file_path_maps");
}

/// The debug info's tables, of the stopped process's modules.
fn buildInfoTable(ctx: Context, query: []const u8) core.Error!void {
    const fr = frameOf(ctx) orelse return;
    if (fr.debugger.dap.session != null) {
        try queryRow(ctx, fr);
        _ = try notByAdapter(ctx, fr);
        return;
    }
    if (try noTable(ctx, fr)) return;
    _ = try build(ctx, fr, query);
}

pub fn buildGlobals(ctx: Context) core.Error!void {
    try buildInfoTable(ctx, "query:globals");
}

pub fn buildThreadLocals(ctx: Context) core.Error!void {
    try buildInfoTable(ctx, "query:thread_locals");
}

pub fn buildTypes(ctx: Context) core.Error!void {
    try buildInfoTable(ctx, "query:types");
}

pub fn buildProcedures(ctx: Context) core.Error!void {
    try buildInfoTable(ctx, "query:procedures");
}
