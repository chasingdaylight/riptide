//! The debugger's commands in the window, its Debug menu, and each frame's
//! work: the engine's events said in the status bar, the commands made
//! messages, the stopped thread's line gone to, and the marks of a file's
//! margins. The commands, their names and their menu letters are the RAD
//! Debugger's (`src/dbg_engine/dbg_engine.mdesk`, `src/raddbg/raddbg.mdesk`,
//! the Control menu of `rd_window_frame` in `src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools. `run` saves and builds first, as `run_program` does.
// cspell:ignore vaddr

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const unsaved = @import("../unsaved.zig");
const Debugger = @import("Debugger.zig");
const target_commands = @import("target_commands.zig");
const Frame = @import("../Frame.zig");
const Place = @import("place.zig").Place;

const Allocator = std.mem.Allocator;
const Mark = ui.editor.debug_margins.Mark;
const Click = ui.editor.debug_margins.Click;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;
const debugging = project_mod.debugging;
const engine = debug.engine;

pub const Kind = enum { run, kill_all, restart, halt, step_into, step_over, step_out, toggle_breakpoint };

pub const specs = [_]Spec{
    .{ .name = "run", .display_name = "Run", .description = "Runs all targets after starting them if they have not been started yet.", .search_tags = "play" },
    .{ .name = "kill_all", .display_name = "Kill All", .description = "Kills all attached processes.", .search_tags = "stop,kill,all" },
    .{ .name = "restart", .display_name = "Restart", .description = "Kills all attached processes, then launches all active targets.", .search_tags = "restart,retry" },
    .{ .name = "halt", .display_name = "Halt", .description = "Halts all attached processes.", .search_tags = "pause" },
    .{ .name = "step_into", .display_name = "Step Into", .description = "Steps once, possibly into function calls, for either source lines or instructions (whichever is selected)." },
    .{ .name = "step_over", .display_name = "Step Over", .description = "Steps once, always over function calls, for either source lines or instructions." },
    .{ .name = "step_out", .display_name = "Step Out", .description = "Runs to the first instruction after the current scope is exited." },
    .{ .name = "toggle_breakpoint", .display_name = "Toggle Line Breakpoint", .description = "Places or removes a breakpoint at a given location (file path and line number, address, or symbol name)." },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The Debug menu's commands, and their letters: the reference's Control
/// menu, with the breakpoint's after them.
pub const menu = [_][]const u8{ "run", "kill_all", "restart", "halt", "", "step_into", "step_over", "step_out", "", "toggle_breakpoint" };
pub const menu_codepoints = [_]u21{ 'r', 'k', 's', 'h', 0, 'i', 'o', 't', 0, 'b' };

comptime {
    std.debug.assert(menu.len == menu_codepoints.len);
}

/// Whether `kind` can run now: Kill All while a debuggee is there, Halt
/// while it runs, Toggle Line Breakpoint in a text tab; the steps wait for
/// the engine's (#253).
pub fn status(fr: *Frame, kind: Kind) Status {
    const d = &fr.debugger;
    return .{ .enabled = switch (kind) {
        .run, .restart => true,
        .kill_all => d.active(),
        .halt => d.running,
        .step_into, .step_over, .step_out => false,
        .toggle_breakpoint => if (fr.textTab(ui.panels.commands.regsFromTree(fr.tree).tab)) |t| fr.documents.find(t.expr) != null else false,
    } };
}

/// Runs the command `kind`; Toggle Line Breakpoint at `regs.string`'s
/// `PATH:LINE`, else at the cursor of the text tab `regs.tab`.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    switch (kind) {
        .run => {
            if (!d.active()) resetHits(fr);
            if (!d.active() and try buildFirst(fr, arena)) {} else try d.push(.run);
        },
        .restart => {
            resetHits(fr);
            if (d.active()) try d.push(.kill_all);
            if (!try buildFirst(fr, arena)) try d.push(.launch_and_run);
        },
        .kill_all => if (d.active()) try d.push(.kill_all) else fr.setStatus("Nothing is being debugged"),
        .halt => if (d.running) try d.push(.halt) else fr.setStatus("Nothing is running"),
        .step_into, .step_over, .step_out => fr.setStatus("Stepping is not there yet"),
        .toggle_breakpoint => try toggle(fr, regs, arena),
    }
}

/// Saves what changed and starts the build when the project has one, for
/// the launch to follow it; whether it did.
fn buildFirst(fr: *Frame, arena: Allocator) Allocator.Error!bool {
    const io = fr.io orelse return false;
    const p = try fr.projects.get(io);
    if (!p.hasBuild(io)) return false;
    if (!try unsaved.saveAll(fr, arena)) return true;
    p.startBuild(io, .build, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            fr.setStatus("Not started: no thread could be started for the build");
            return true;
        },
    };
    fr.debugger.launch_after_build = true;
    fr.setStatus("Building before the run");
    return true;
}

fn toggle(fr: *Frame, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    var path: []const u8 = "";
    var line: u32 = 0;
    var column: u32 = 1;
    if (regs.string.len != 0) {
        const loc = debugging.parseLocation(regs.string);
        path = loc.file;
        line = loc.line;
        column = @max(1, loc.column);
    } else {
        const t = fr.textTab(regs.tab) orelse return;
        const doc = fr.documents.find(t.expr) orelse return;
        const pt = doc.buf.pointOf(doc.buf.primarySelection().cursor);
        path = doc.path;
        line = @intCast(pt.row + 1);
        column = @intCast(pt.column + 1);
    }
    if (path.len == 0 or line == 0) return;
    const p = try fr.projects.get(io);
    const full = try fr.projects.absolute(arena, io, path);
    const put = p.toggleBreakpoint(io, full, line, column) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => return fr.setStatus("The breakpoint is kept until the project's settings can be written"),
    };
    fr.setStatus(try arena.print("{s} {s}:{d}", .{ if (put) "Breakpoint at" else "No breakpoint at", std.Io.Dir.path.basename(path), line }));
}

/// What the commands are run with: the project's targets and its enabled
/// breakpoints, their files absolute, in `arena`.
fn inputs(fr: *Frame, arena: Allocator) Allocator.Error!Debugger.Inputs {
    const p = if (fr.projects.current) |*p| p else return .{};
    const dbg = &p.settings.debugging;
    var bps: std.ArrayList(engine.Breakpoint) = .empty;
    for (dbg.breakpoints.items, 0..) |b, i| {
        if (!b.enabled) continue;
        try bps.append(arena, .{
            .id = i + 1,
            .file_path = if (b.file.len != 0) try debugging.absolute(arena, p.root, b.file) else "",
            .line = b.line,
            .vaddr_expr = b.address,
            .condition = b.condition,
        });
    }
    return .{ .targets = dbg.targets.items, .breakpoints = bps.items, .folder = p.root };
}

/// A frame's work, after the build's: the launch a build waited for, the
/// events said, the commands sent, the stopped line gone to once.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    if (d.launch_after_build) if (fr.projects.current) |*p| if (!p.build.running()) {
        d.launch_after_build = false;
        const ok = if (p.build.end) |e| e == .exited and e.exited == 0 else false;
        if (ok) {
            _ = try target_commands.fromInstall(fr, arena);
            try d.push(.launch_and_run);
        } else fr.setStatus("Not started: the build failed");
    };
    if (d.engine) |e| for (try e.di.takeEvents(arena)) |ev| {
        const name = std.Io.Dir.path.basename(ev.string);
        fr.setStatus(try switch (ev.kind) {
            .conversion_started => arena.print("Converting the debug info {s}", .{name}),
            .conversion_ended => arena.print("Converted the debug info {s}", .{name}),
            .conversion_failed => arena.print("The debug info {s} could not be had", .{name}),
        });
    };
    for (try d.poll(arena)) |ev| {
        if (try said(d, arena, ev)) |text| fr.setStatus(text);
        if (ev.kind == .stopped and ev.cause == .user_breakpoint) countHit(fr, ev.u64_code);
    }
    d.tick(try inputs(fr, arena)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoTarget => fr.setStatus("No target to run: add one (Add Target), or enable one in Targets"),
    };
    try d.flush();
    if (d.place_new) {
        d.place_new = false;
        const s = d.stopped orelse return;
        const pl = s.place orelse return;
        try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:1", .{ pl.file, pl.line }) });
        if (!d.place_quiet) fr.setStatus(try arena.print("{s} at {s}:{d}", .{ stopWhy(d.last_stop), std.Io.Dir.path.basename(pl.file), pl.line }));
        d.place_quiet = false;
    }
}

/// A stop at breakpoint `id` (its number from 1) counted, as the
/// reference's `hit_count`.
fn countHit(fr: *Frame, id: u64) void {
    const p = if (fr.projects.current) |*p| p else return;
    const bps = p.settings.debugging.breakpoints.items;
    if (id == 0 or id > bps.len) return;
    bps[@intCast(id - 1)].hit_count += 1;
}

/// A launch with nothing running, or a restart, counts hits again.
fn resetHits(fr: *Frame) void {
    const p = if (fr.projects.current) |*p| p else return;
    p.settings.debugging.resetHits();
}

/// What the status bar says of `ev`, if anything.
fn said(d: *const Debugger, arena: Allocator, ev: engine.Event) Allocator.Error!?[]const u8 {
    return switch (ev.kind) {
        .started => "Running",
        // the run that ends with the last process: its exit code says it;
        // a run with nothing started: the launch's error says it
        .stopped => if (d.processes == 0 and (ev.cause == .finished or ev.cause == .@"error"))
            (if (d.launch_error.items.len != 0) d.launch_error.items else null)
        else
            stopWhy(ev),
        .end_proc => try arena.print("The program exited with code {d}", .{ev.u64_code}),
        .@"error" => if (ev.msg_id != 0) ev.string else try arena.print("The debugger: {s}", .{ev.string}),
        else => null,
    };
}

/// Why the debuggees stopped, as the status bar says it.
fn stopWhy(ev: ?engine.Event) []const u8 {
    const e = ev orelse return "Stopped";
    return switch (e.cause) {
        .user_breakpoint => "Stopped at a breakpoint",
        .entry_point => "Stopped at the entry point",
        .interrupted_by_exception => "Stopped by an exception",
        .interrupted_by_trap => "Stopped by a trap",
        .interrupted_by_halt => "Halted",
        .@"error" => "Stopped by an error",
        .null, .finished => "Stopped",
    };
}

/// The marks of the margins of the file `path`: its breakpoints, and the
/// stopped thread if it is in it, in `arena`.
pub fn marks(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error![]const Mark {
    const io = fr.io orelse return &.{};
    const p = if (fr.projects.current) |*p| p else return &.{};
    const here = try debugging.normalized(arena, "", try fr.projects.absolute(arena, io, path));
    var out: std.ArrayList(Mark) = .empty;
    for (p.settings.debugging.breakpoints.items, 0..) |b, i| {
        if (b.file.len == 0 or b.line == 0) continue;
        if (!std.mem.eql(u8, try debugging.normalized(arena, p.root, b.file), here)) continue;
        try out.append(arena, .{ .line = b.line - 1, .kind = .breakpoint, .disabled = !b.enabled, .id = i + 1 });
    }
    if (fr.debugger.stopped) |s| if (threadPlace(fr)) |pl| if (pl.line != 0 and std.mem.eql(u8, try debugging.normalized(arena, "", pl.file), here)) {
        const why = if (fr.debugger.last_stop) |e| e.cause else .null;
        const bad = why == .interrupted_by_exception or why == .interrupted_by_trap or why == .interrupted_by_halt;
        const unwound = if (fr.debugger.stack.selectedRow()) |r| r.unwind_count != 0 else false;
        try out.append(arena, .{ .line = pl.line - 1, .kind = .thread, .bad = bad, .unwound = unwound, .id = @as(u64, s.thread.gen) << 32 | s.thread.index });
    };
    return out.items;
}

/// Where the stopped thread is marked: at the frame selected in its call
/// stack, as the reference marks the thread at its unwound address.
fn threadPlace(fr: *const Frame) ?Place {
    const s = fr.debugger.stopped orelse return null;
    const stack = &fr.debugger.stack;
    if (stack.selected != 0) if (stack.selectedRow()) |r| return r.place;
    return s.place;
}

/// What a click in the margins of `path` does: an empty row of the
/// catchall margin, or a breakpoint, toggles the line's breakpoint.
pub fn clicked(fr: *Frame, arena: Allocator, path: []const u8, click: Click, shown: []const Mark) Allocator.Error!void {
    if (click.priority) return;
    if (click.mark) |i| if (i < shown.len and shown[i].kind != .breakpoint) return;
    try fr.queue.push("toggle_breakpoint", .{ .string = try arena.print("{s}:{d}", .{ path, click.line + 1 }) });
}

/// Whether frames must go on: the stopped thread's place is looked up.
pub fn animating(fr: *const Frame) bool {
    return fr.debugger.place_pending or !fr.debugger.stack.done;
}
