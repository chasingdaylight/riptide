//! The debugger's commands in the window, its Debug menu, and each frame's
//! work: the engine's events said in the status bar, the commands made
//! messages, and the stopped thread's line gone to (the margins are
//! `margins.zig`). The commands, their names and their menu letters are the RAD
//! Debugger's (`src/dbg_engine/dbg_engine.mdesk`, `src/raddbg/raddbg.mdesk`,
//! the Control menu of `rd_window_frame` in `src/raddbg/raddbg_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools. `run` saves and builds first, as `run_program` does.

const std = @import("std");
const path_map_commands = @import("path_map_commands.zig");
const path_maps = @import("../../project/path_maps.zig");
const debug = @import("../../debug/__root__.zig");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const beside_terminal = @import("../beside_terminal.zig");
const unsaved = @import("../unsaved.zig");
const disasm_view = @import("disasm/view.zig");
const download = @import("download.zig");
const break_on_change = @import("break_on_change.zig");
const crash_dump = @import("crash_dump.zig");
const go_to_memory = @import("memory/go_to.zig");
const memory_view = @import("memory/view.zig");
const Debugger = @import("Debugger.zig");
const dap_link = @import("dap_link.zig");
const Engine = @import("Engine.zig");
const place_mod = @import("place.zig");
const step_into_function = @import("step_into_function.zig");
const stepping = @import("stepping.zig");
const stop_focus = @import("stop_focus.zig");
const target_commands = @import("target_commands.zig");
const watch_views = @import("watch/views.zig");
const watch_toggle = @import("watch/toggle.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;
const debugging = project_mod.debugging;
const engine = debug.engine;

pub const Kind = enum {
    run,
    kill_all,
    restart,
    halt,
    run_with_exception,
    step_into,
    step_over,
    step_out,
    step_into_inst,
    step_over_inst,
    step_into_line,
    step_over_line,
    step_to_exit,
    toggle_breakpoint,
    run_to_line,
    set_next_statement,
    toggle_watch_expr_at_cursor,
    toggle_watch_expr_at_mouse,
    goto_address,
    go_to_memory,
    break_when_value_changes,
    download_debug_info,
};

pub const specs = [_]Spec{
    .{ .name = "run", .display_name = "Run", .icon = .play, .description = "Runs all targets after starting them if they have not been started yet.", .search_tags = "play" },
    .{ .name = "kill_all", .display_name = "Kill All", .icon = .stop, .description = "Kills all attached processes.", .search_tags = "stop,kill,all" },
    .{ .name = "restart", .display_name = "Restart", .icon = .redo, .description = "Kills all attached processes, then launches all active targets.", .search_tags = "restart,retry" },
    .{ .name = "halt", .display_name = "Halt", .icon = .pause, .description = "Halts all attached processes.", .search_tags = "pause" },
    .{ .name = "run_with_exception", .display_name = "Run With Exception", .icon = .play, .description = "Runs, giving the program the exception it is stopped at, which Run keeps from it.", .search_tags = "continue,pass,handle" },
    .{ .name = "step_into", .display_name = "Step Into", .icon = .step_into, .description = "Steps once, possibly into function calls, for either source lines or instructions (whichever is selected)." },
    .{ .name = "step_over", .display_name = "Step Over", .icon = .step_over, .description = "Steps once, always over function calls, for either source lines or instructions." },
    .{ .name = "step_out", .display_name = "Step Out", .icon = .step_out, .description = "Runs to the first instruction after the current scope is exited." },
    .{ .name = "step_into_inst", .display_name = "Step Into (Assembly)", .icon = .step_into, .description = "Performs a step that goes into calls, at the instruction level.", .search_tags = "single,step,thread" },
    .{ .name = "step_over_inst", .display_name = "Step Over (Assembly)", .icon = .step_over, .description = "Performs a step that skips calls, at the instruction level.", .search_tags = "single,step,thread" },
    .{ .name = "step_into_line", .display_name = "Step Into (Line)", .icon = .step_into, .description = "Performs a step that goes into calls, at the source code line level.", .search_tags = "step,thread" },
    .{ .name = "step_over_line", .display_name = "Step Over (Line)", .icon = .step_over, .description = "Performs a step that skips calls, at the source code line level.", .search_tags = "step,thread" },
    .{ .name = "step_to_exit", .display_name = "Step To Exit", .icon = .step_out, .description = "Runs to the first encountered instruction which will exit the current scope." },
    .{ .name = "toggle_breakpoint", .display_name = "Toggle Line Breakpoint", .icon = .circle_filled, .description = "Places or removes a breakpoint at a given location (file path and line number, address, or symbol name)." },
    .{ .name = "run_to_line", .display_name = "Run To Line", .icon = .play, .description = "Runs until a particular source line is hit." },
    .{ .name = "set_next_statement", .display_name = "Set Next Statement", .icon = .right_arrow, .description = "Sets the selected thread's instruction pointer to the cursor's position." },
    .{ .name = "toggle_watch_expr_at_cursor", .display_name = "Toggle Watch Expression At Cursor", .icon = .binoculars, .description = "Adds or removes the expression that the cursor or selection is currently over to the watches.", .search_tags = "watch" },
    .{ .name = "toggle_watch_expr_at_mouse", .display_name = "Toggle Watch Expression At Mouse", .icon = .binoculars, .description = "Adds or removes the expression that the mouse is currently over to the watches.", .search_tags = "watch" },
    .{ .name = "goto_address", .display_name = "Go To Address", .description = "Jumps to an address in the current memory or disassembly view." },
    .{ .name = "go_to_memory", .display_name = "Go To Memory", .icon = .grid, .description = "Finds the specified expression in the memory view. Opens the memory view if necessary.", .filter_tags = "{memory_eval_commands}" },
    .{ .name = "break_when_value_changes", .display_name = "Break When Value Changes", .icon = .circle_filled, .description = "Adds a new write data breakpoint for this variable's range.", .search_tags = "data,watch,hardware", .filter_tags = "{memory_eval_commands}" },
    .{ .name = "download_debug_info", .display_name = "Download Debug Info", .description = "Downloads the debug info of the selected frame's module from the symbol servers, though downloads are off.", .search_tags = "symbols,pdb" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The Debug menu's commands, and their letters: the reference's Control
/// menu, with the breakpoint's, run to line and set next statement after
/// them.
pub const menu = [_][]const u8{ "run", "kill_all", "restart", "halt", "run_with_exception", "", "step_into", "step_into_function", "step_over", "step_out", "", "attach", "detach", "open_crash_dump", "open_crash_dump_in_engine", "write_crash_dump", "", "toggle_breakpoint", "run_to_line", "set_next_statement", "return_from_frame", "return_from_frame_with_value", "restart_frame" };
pub const menu_codepoints = [_]u21{ 'r', 'k', 's', 'h', 'x', 0, 'i', 'u', 'o', 't', 0, 'a', 'd', 'c', 'e', 'w', 0, 'b', 'l', 'n', 'f', 'v', 'm' };

comptime {
    std.debug.assert(menu.len == menu_codepoints.len);
}

/// Whether `kind` can run now: Kill All while a debuggee is there, Halt
/// while it runs, Toggle Line Breakpoint and the watch toggle in a text
/// tab; Step Into and Over while nothing runs, the other steps while a
/// debuggee is there and stopped, as the reference's buttons; Set Next
/// Statement in a text tab while stopped.
pub fn status(fr: *Frame, kind: Kind) Status {
    const d = &fr.debugger;
    // what a debug adapter is not asked for
    const adapter = dap_link.inUse(fr);
    return .{ .enabled = switch (kind) {
        .run, .restart => !d.waiting(),
        .kill_all => d.active(),
        .halt => d.running,
        .run_with_exception => !adapter and d.stopped != null and !d.running and !d.onDump() and atException(d),
        .step_into, .step_over => !d.running,
        .step_out, .step_into_inst, .step_over_inst, .step_into_line, .step_over_line, .step_to_exit => d.processes != 0 and !d.running,
        .set_next_statement => (!adapter or dap_link.can(fr, "goto_targets")) and d.stopped != null and !d.running and inTextTab(fr),
        .run_to_line, .toggle_breakpoint, .toggle_watch_expr_at_cursor => inTextTab(fr),
        .toggle_watch_expr_at_mouse => true,
        .goto_address => (!adapter or dap_link.can(fr, "read_memory")) and addressTab(fr, ui.panels.commands.regsFromTree(fr.tree).tab) != null,
        .go_to_memory => (!adapter or dap_link.can(fr, "read_memory")) and d.stopped != null and !d.running,
        .break_when_value_changes => !adapter and d.stopped != null and !d.running and !d.onDump(),
        .download_debug_info => !adapter and d.stopped != null and !d.running,
    } };
}

/// Whether the debuggees are stopped at an exception, which an adapter's
/// own Run deals with.
fn atException(d: *const Debugger) bool {
    const e = d.last_stop orelse return false;
    return e.cause == .interrupted_by_exception;
}

fn inTextTab(fr: *Frame) bool {
    const t = fr.textTab(ui.panels.commands.regsFromTree(fr.tree).tab) orelse return false;
    return fr.documents.find(t.expr) != null;
}

/// Runs the command `kind`; Toggle Line Breakpoint at `regs.string`'s
/// `PATH:LINE`, else at the cursor of the text tab `regs.tab`.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    try d.lines.follow(fr, arena);
    switch (kind) {
        .run => {
            if (!d.active()) resetHits(fr);
            if (!d.active() and try buildFirst(fr, arena)) {} else try d.push(.run);
        },
        .restart => {
            resetHits(fr);
            if (d.active()) try d.push(.kill_all);
            if (!try buildFirst(fr, arena)) {
                try d.lines.renew(fr);
                try d.push(.launch_and_run);
            }
        },
        .kill_all => if (d.active()) try d.push(.kill_all) else fr.setStatus("Nothing is being debugged"),
        .halt => if (d.running) try d.push(.halt) else fr.setStatus("Nothing is running"),
        .run_with_exception => if (atException(d) and !d.running) try d.push(.continue_with_exception) else fr.setStatus("The program is not stopped at an exception"),
        .step_into, .step_over => {
            if (!d.active()) resetHits(fr);
            if (!d.active() and try buildFirst(fr, arena)) {
                d.launch_into = true;
            } else try d.push(if (kind == .step_into) .step_into else .step_over);
        },
        .step_out => try d.push(.step_out),
        .step_into_inst => try d.push(.step_into_inst),
        .step_over_inst => try d.push(.step_over_inst),
        .step_into_line => try d.push(.step_into_line),
        .step_over_line => try d.push(.step_over_line),
        .step_to_exit => try d.push(.step_to_exit),
        .set_next_statement => try setNext(fr, regs, arena),
        .toggle_breakpoint => try toggle(fr, regs, arena),
        .run_to_line => try runTo(fr, regs, arena),
        .toggle_watch_expr_at_cursor => try watch_toggle.atCursor(fr, regs, arena),
        .toggle_watch_expr_at_mouse => try watch_toggle.atMouse(fr, arena),
        .goto_address => try gotoAddress(fr, regs),
        .go_to_memory => try go_to_memory.run(fr, regs),
        .break_when_value_changes => try break_on_change.run(fr, regs, arena),
        .download_debug_info => try download.run(fr, arena),
    }
}

/// The Disassembly or Memory tab `id`, if it is one.
fn addressTab(fr: *Frame, id: ui.panels.Panel.Id) ?*ui.panels.Tab {
    const t = fr.tree.tabFromId(id) orelse return null;
    return if (std.mem.eql(u8, t.view, disasm_view.name) or std.mem.eql(u8, t.view, memory_view.name)) t else null;
}

/// Go To Address in tab `regs.tab`: the Disassembly view's row or the
/// Memory view's address bar, with `regs.string` gone to where there is
/// one.
fn gotoAddress(fr: *Frame, regs: ui.commands.Regs) Allocator.Error!void {
    const t = addressTab(fr, regs.tab) orelse return fr.setStatus("Go To Address goes in a Disassembly or Memory tab");
    if (std.mem.eql(u8, t.view, disasm_view.name)) return disasm_view.gotoAddress(fr, t.id, regs.string);
    return memory_view.gotoAddress(fr, t.id, regs.string);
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
    try fr.debugger.lines.renew(fr);
    fr.debugger.lines.for_build = true;
    fr.setStatus("Building before the run");
    return true;
}

/// `launch_and_run` and `launch_and_step_into`: target `i` alone started,
/// after the build where nothing runs.
pub fn launchOnly(fr: *Frame, i: usize, into: bool, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    d.launch_only = i;
    if (d.live() == 0 and !d.running and !d.waiting() and d.dap.session == null) {
        resetHits(fr);
        if (try buildFirst(fr, arena)) {
            d.launch_into = into;
            return;
        }
    }
    try d.push(if (into) .launch_and_step_into else .launch_and_run);
}

const At = struct { path: []const u8, line: u32, column: u32 };

/// A line of a file: `regs.string`'s `PATH:LINE`, else the cursor's in the
/// text tab `regs.tab`; the path absolute, in `arena`.
fn locationOf(fr: *Frame, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!?At {
    const io = fr.io orelse return null;
    var at: At = .{ .path = "", .line = 0, .column = 1 };
    if (regs.string.len != 0) {
        const loc = debugging.parseLocation(regs.string);
        at = .{ .path = loc.file, .line = loc.line, .column = @max(1, loc.column) };
    } else {
        const t = fr.textTab(regs.tab) orelse return null;
        const doc = fr.documents.find(t.expr) orelse return null;
        const pt = doc.buf.pointOf(doc.buf.primarySelection().cursor);
        at = .{ .path = doc.path, .line = @intCast(pt.row + 1), .column = @intCast(pt.column + 1) };
    }
    if (at.path.len == 0 or at.line == 0) return null;
    at.path = try fr.projects.absolute(arena, io, at.path);
    return at;
}

fn toggle(fr: *Frame, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const at = try locationOf(fr, regs, arena) orelse return;
    const p = try fr.projects.get(io);
    const put = p.toggleBreakpoint(io, at.path, at.line, at.column) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => return fr.setStatus("The breakpoint is kept until the project's settings can be written"),
    };
    fr.setStatus(try arena.print("{s} {s}:{d}", .{ if (put) "Breakpoint at" else "No breakpoint at", std.Io.Dir.path.basename(at.path), at.line }));
}

/// `run_to_line`: runs, or builds, launches and runs, to the line, with a
/// breakpoint there for the selected thread alone until the next stop.
fn runTo(fr: *Frame, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const at = try locationOf(fr, regs, arena) orelse return;
    const d = &fr.debugger;
    if (d.onDump()) return fr.setStatus("Cannot run a thread from a dump file.");
    if (!d.active()) {
        resetHits(fr);
        if (!try buildFirst(fr, arena)) {
            try d.lines.renew(fr);
            try d.push(.run);
        }
    } else try d.push(.run);
    // as it was built
    try d.setRunTo(at.path, try d.lines.toBuilt(fr, at.path, at.line));
    if (!d.launch_after_build) fr.setStatus(try arena.print("Running to {s}:{d}", .{ std.Io.Dir.path.basename(at.path), at.line }));
}

/// `set_next_statement`: the stopped thread goes on from the first address
/// of the cursor's line (`SetThreadIP`).
fn setNext(fr: *Frame, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    var at = try locationOf(fr, regs, arena) orelse return;
    at.line = try fr.debugger.lines.toBuilt(fr, at.path, at.line);
    if (fr.debugger.dap.session != null) {
        if (try dap_link.setNext(fr, at.path, at.line)) |text| fr.setStatus(text);
        return;
    }
    if (try stepping.setNextStatement(&fr.debugger, arena, at.path, at.line)) |text| fr.setStatus(text);
}

/// What the commands are run with: the project's targets and its enabled
/// breakpoints, their files absolute and their lines as built, in `arena`.
fn inputs(fr: *Frame, arena: Allocator) Allocator.Error!Debugger.Inputs {
    const p = if (fr.projects.current) |*p| p else return .{};
    const dbg = &p.settings.debugging;
    var bps: std.ArrayList(engine.Breakpoint) = .empty;
    const maps = try path_map_commands.all(fr, arena);
    for (dbg.breakpoints.items, 0..) |b, i| {
        if (!b.enabled) continue;
        const file = if (b.file.len != 0) try debugging.absolute(arena, p.root, b.file) else "";
        // one for each path its debug info may have
        for (try path_maps.sources(arena, maps, file)) |f| try bps.append(arena, .{
            .id = i + 1,
            .file_path = f,
            .line = try fr.debugger.lines.toBuilt(fr, file, b.line),
            .vaddr_expr = b.address,
            .module = std.mem.trim(u8, b.module, " \t"),
            .condition = b.condition,
            .ignore_hits = b.ignore_hits,
            .log_message = b.log_message,
            .flags = .{ .break_on_write = b.break_on_write, .break_on_read = b.break_on_read, .break_on_execute = b.break_on_execute, .module_unload = b.module_unload },
            .size = b.address_range_size,
        });
    }
    const past = try std.mem.concat(arena, engine.step_past.StepPast, &.{ fr.user_debugging.steps_past, dbg.steps_past.items });
    return .{ .targets = try targetsOf(fr, arena, dbg.targets.items), .breakpoints = bps.items, .folder = p.root, .exception_filters = dbg.exception_filters, .path_maps = maps, .steps_past = past };
}

/// The targets a launch is of: `list`, or the one asked for alone.
pub fn targetsOf(fr: *const Frame, arena: Allocator, list: []const debugging.Target) Allocator.Error![]const debugging.Target {
    const i = fr.debugger.launch_only orelse return list;
    if (i >= list.len) return list;
    const one = try arena.dupe(debugging.Target, list[i..][0..1]);
    one[0].enabled = true;
    return one;
}

/// A frame's work, after the build's: the launch a build waited for, the
/// events said, the commands sent, the stopped line gone to once.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    try d.lines.follow(fr, arena);
    if (d.engine) |*e| try e.maps.set(try path_map_commands.all(fr, arena));
    if (d.launch_after_build) if (fr.projects.current) |*p| if (!p.build.running()) {
        d.launch_after_build = false;
        const ok = if (p.build.end) |e| e == .exited and e.exited == 0 else false;
        if (ok) {
            _ = try target_commands.fromInstall(fr, arena);
            try d.push(if (d.launch_into) .launch_and_step_into else .launch_and_run);
        } else {
            d.lines.for_build = false;
            fr.setStatus("Not started: the build failed");
        }
        d.launch_into = false;
    };
    if (d.engine) |e| for (try e.di.takeEvents(arena)) |ev| {
        const name = std.Io.Dir.path.basename(ev.string);
        // what is downloaded may be a crash dump's module itself
        const what = if (std.ascii.endsWithIgnoreCase(name, ".pdb")) "debug info" else "image";
        fr.setStatus(try switch (ev.kind) {
            .conversion_started => arena.print("Converting the debug info {s}", .{name}),
            .conversion_ended => arena.print("Converted the debug info {s}", .{name}),
            .conversion_failed => arena.print("The debug info {s} could not be had", .{name}),
            .download_started => arena.print("Downloading the {s} {s}", .{ what, name }),
            .download_ended => arena.print("Downloaded the {s} {s}", .{ what, name }),
            .download_failed => arena.print("The {s} {s} could not be downloaded", .{ what, name }),
        });
    };
    // a launch, unless a build took them when it started
    if (!d.active() and !d.launch_after_build and d.cmds.items.len != 0) {
        if (!d.lines.for_build) try d.lines.renew(fr);
        d.lines.for_build = false;
    }
    const adapter = dap_link.inUse(fr);
    const evs = if (adapter) try dap_link.poll(fr, arena) else try d.poll(arena);
    for (evs) |ev| {
        if (try said(d, arena, ev)) |text| fr.setStatus(text);
        // what the program writes, to the debugger or on its console (#329)
        if (ev.kind == .debug_string or ev.kind == .output) {
            try fr.output.write(ev.string);
            try d.wrote(ev.string);
        }
        // the Files view shows it
        if (ev.kind == .crash_dump_written) fr.projects.markStale();
        // the engine counts every hit; an adapter says only its stops
        if (ev.kind == .breakpoint_hit) countHit(fr, ev.u64_code, ev.hits);
        if (ev.kind == .breakpoint_bound) if (breakpointOf(fr, ev.u64_code)) |b| {
            b.bound = .yes;
        };
        if (adapter and ev.kind == .stopped and ev.cause == .user_breakpoint) countHit(fr, ev.u64_code, null);
    }
    if (d.dap.members.items.len == 0) d.dap.detached.clearRetainingCapacity();
    if (adapter) {
        try step_into_function.poll(fr);
        try dap_link.tick(fr, arena);
    } else d.tick(try inputs(fr, arena)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoTarget => fr.setStatus("No target to run: add one (Add Target), or enable one in Targets"),
    };
    // those a run is given for the first time have no code until it says so
    if (!adapter) for (d.msgs.items) |m| if (m.kind == .run) for (m.user_bps) |x| if (breakpointOf(fr, x.id)) |b| {
        if (b.bound == .unknown and x.module.len == 0) b.bound = .no;
    };
    if (!adapter) try path_map_commands.poll(fr, arena);
    // the view its output goes to, as a build's (#650)
    for (d.msgs.items) |m| if (m.kind == .launch and m.capture_output) try beside_terminal.showOutput(fr);
    if (!d.launch_after_build) d.launch_only = null;
    if (d.user_error) |text| {
        fr.setStatus(text);
        d.user_error = null;
    }
    try d.flush();
    if (d.place_new) {
        d.place_new = false;
        const s = d.stopped orelse return;
        var pl = s.place orelse return;
        pl.line = try d.lines.toNow(fr, pl.file, pl.line);
        // a Disassembly tab with the focus keeps its panel (`prefer_disasm`)
        if (!d.place_frame and (!d.prefer_disasm or !disasmFocused(fr))) try stop_focus.goTo(fr, arena, try arena.print("{s}:{d}:1", .{ pl.file, pl.line }));
        if (!d.place_quiet) fr.setStatus(try arena.print("{s} at {s}:{d}", .{ try stopWhy(arena, d.last_stop), std.Io.Dir.path.basename(pl.file), pl.line }));
        d.place_quiet = false;
    }
    if (d.place_frame and d.stack.done and !d.place_pending) {
        d.place_frame = false;
        try watch_views.select(fr, arena, d.stack.selected);
    }
    if (d.place_none and d.stack.done) {
        d.place_none = false;
        if (d.engine) |*e| if (d.stopped) |s| fr.setStatus(try elsewhere(arena, e, d, s));
    }
}

/// What the status bar says of a stop at an address without a line (in a
/// system DLL, say): its module, its function and the nearest frame with
/// a line. Not the reference's, whose status says the stop alone.
fn elsewhere(arena: Allocator, e: *Engine, d: *const Debugger, s: Debugger.Stopped) Allocator.Error![]const u8 {
    const why = try stopWhy(arena, d.last_stop);
    const function = if (d.stack.rows.len != 0) d.stack.rows[0].place.procedure else "";
    const in = if (try place_mod.moduleOf(e, arena, s.process, s.vaddr)) |m|
        if (function.len != 0) try arena.print("{s} in {s} ({s})", .{ why, m.name, function }) else try arena.print("{s} in {s}", .{ why, m.name })
    else
        try arena.print("{s} at 0x{x}", .{ why, s.vaddr });
    for (d.stack.rows, 0..) |r, i| {
        if (r.place.line == 0) continue;
        const name = if (r.place.procedure.len != 0) r.place.procedure else "?";
        return arena.print("{s}; the nearest line is {s}:{d} in {s} (frame {d})", .{ in, std.Io.Dir.path.basename(r.place.file), r.place.line, name, i });
    }
    return in;
}

/// Whether the focused panel shows a Disassembly tab.
fn disasmFocused(fr: *const Frame) bool {
    const t = fr.tree.focused.selected_tab orelse return false;
    return std.mem.eql(u8, t.view, disasm_view.name);
}

/// A hit of breakpoint `id` (its number from 1), the reference's
/// `hit_count`: the `hits`th since the launch, or one more.
fn countHit(fr: *Frame, id: u64, hits: ?u64) void {
    const b = breakpointOf(fr, id) orelse return;
    b.hit_count = hits orelse b.hit_count + 1;
}

/// The project's breakpoint `id`, its number from 1.
fn breakpointOf(fr: *Frame, id: u64) ?*debugging.Breakpoint {
    const p = if (fr.projects.current) |*p| p else return null;
    const bps = p.settings.debugging.breakpoints.items;
    return if (id == 0 or id > bps.len) null else &bps[@intCast(id - 1)];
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
        .stopped => if (ev.msg_id != 0 and ev.msg_id == d.detach_id)
            null
        else if (ev.msg_id != 0 and ev.msg_id == d.attach_id)
            (if (ev.os_id != 0) try arena.print("Attached to process {d}", .{ev.os_id}) else null)
        else if (ev.msg_id != 0 and ev.msg_id == d.dump_id)
            try crash_dump.opened(d, arena, try stopWhy(arena, ev), ev)
        else if (d.processes == 0 and (ev.cause == .finished or ev.cause == .@"error"))
            (if (d.launch_error.items.len != 0) d.launch_error.items else null)
        else
            try stopWhy(arena, ev),
        .end_proc => if (engine.isDump(ev.entity)) "Closed the crash dump" else if (engine.isRemote(ev.entity) and ev.string.len != 0) ev.string else if (d.dap.wasDetached(ev.entity) or (ev.msg_id != 0 and ev.msg_id == d.detach_id)) "Detached" else try arena.print("The program exited with code {d}", .{ev.u64_code}),
        .crash_dump_written => try arena.print("Wrote the crash dump {s}", .{std.Io.Dir.path.basename(ev.string)}),
        .@"error" => if (ev.msg_id != 0) ev.string else try arena.print("The debugger: {s}", .{ev.string}),
        else => null,
    };
}

/// Why the debuggees stopped, as the status bar says it; an exception as
/// the reference explains it (`rd_stop_explanation_fstrs_from_ctrl_event`).
pub fn stopWhy(arena: Allocator, ev: ?engine.Event) Allocator.Error![]const u8 {
    const e = ev orelse return "Stopped";
    return switch (e.cause) {
        .user_breakpoint => {
            if (e.of_module) return arena.print("Stopped as a module was {s}: {s}", .{ if (e.bp_flags.module_unload) "unloaded" else "loaded", e.string });
            const at = if (e.bp_flags.trapFlags() == 0) "a breakpoint" else try arena.print("data breakpoint {d}, {s}", .{ e.u64_code, accessed(e.bp_flags) });
            return if (e.string.len == 0) arena.print("Stopped at {s}", .{at}) else arena.print("Stopped at {s} whose condition could not be evaluated ({s})", .{ at, e.string });
        },
        .entry_point => "Stopped at the entry point",
        .interrupted_by_exception => switch (e.exception_kind) {
            .memory_read => arena.print("Stopped by an exception: Access violation reading from address 0x{x}", .{e.vaddr_rng.min}),
            .memory_write => arena.print("Stopped by an exception: Access violation writing to address 0x{x}", .{e.vaddr_rng.min}),
            .memory_execute => arena.print("Stopped by an exception: Access violation executing at address 0x{x}", .{e.vaddr_rng.min}),
            .cpp_throw, .null => blk: {
                if (e.thrown.type_name.len != 0) break :blk thrownWhy(arena, e.thrown);
                if (e.exception_kind == .cpp_throw) break :blk arena.print("Stopped by a C++ exception: 0x{x}", .{e.exception_code});
                // a debug adapter's words for it
                if (e.exception_code == 0 and e.string.len != 0) break :blk arena.print("Stopped by an exception: {s}", .{e.string});
                const name = engine.exception_codes.display(e.exception_code);
                if (name.len == 0) break :blk arena.print("Stopped by an exception: 0x{x}", .{e.exception_code});
                break :blk arena.print("Stopped by an exception: 0x{x} ({s})", .{ e.exception_code, name });
            },
        },
        .interrupted_by_trap => "Stopped by a trap",
        .interrupted_by_halt => "Halted",
        .interrupted_by_bug_check => e.string,
        .@"error" => "Stopped by an error",
        .null, .finished => "Stopped",
    };
}

/// The type thrown and its text, on one line.
fn thrownWhy(arena: Allocator, t: engine.Thrown) Allocator.Error![]const u8 {
    if (t.message.len == 0) return arena.print("Stopped by a C++ exception: {s}", .{t.type_name});
    const text = try arena.dupe(u8, t.message);
    for (text) |*ch| if (std.ascii.isControl(ch.*)) {
        ch.* = ' ';
    };
    return arena.print("Stopped by a C++ exception: {s} (\"{s}\")", .{ t.type_name, text });
}

/// What a data breakpoint stops after; the processor does not say which.
fn accessed(f: engine.BreakpointFlags) []const u8 {
    if (f.break_on_read) return "after a read or a write";
    return if (f.break_on_write) "after a write" else "before it runs";
}

/// Whether frames must go on: the stopped thread's place is looked up. A
/// debug adapter's answers draw a frame as they come.
pub fn animating(fr: *const Frame) bool {
    if (fr.debugger.dap.session != null) return fr.debugger.dap.hasEvents();
    return fr.debugger.place_pending or !fr.debugger.stack.done or (fr.debugger.thread_wait != null and fr.debugger.engine != null);
}
