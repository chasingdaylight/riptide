//! The debugger's commands through a debug adapter (#261), where the
//! project's `debug_adapter` setting names one: a session of it
//! (`debug.dap.Session`) is started for each target to launch, run,
//! stepped, halted and ended together (`dap_group.zig`) by the same
//! commands, given the project's breakpoints and watches, and what they say
//! kept as the engine's events are (`Debugger.apply`): the stopped thread's
//! call stack, the threads and modules for the lists. RIPTIDE's own engine
//! stays the default (#6).

const std = @import("std");
const dap_types = @import("rstd").dap.types;
const debug = @import("../../debug/__root__.zig");
const project = @import("../../project/__root__.zig");
const beside_terminal = @import("../beside_terminal.zig");
const commands = @import("commands.zig");
const dap_group = @import("dap_group.zig");
const Debugger = @import("Debugger.zig");
const frames = @import("frames.zig");
const snapshot = @import("snapshot.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Session = debug.dap.Session;
const Event = debug.engine.Event;

/// The command line of the project's adapter; empty for none.
fn setting(fr: *const Frame) []const u8 {
    const p = if (fr.projects.current) |*p| p else return "";
    return std.mem.trim(u8, p.settings.debug_adapter, " \t");
}

/// Whether the project's adapter is RIPTIDE's own on Windows's Debugger
/// Engine.
fn isOwn(fr: *const Frame) bool {
    return std.mem.eql(u8, setting(fr), debug.dap.adapters.dbgeng);
}

/// Whether the project names an adapter.
pub fn isNamed(fr: *const Frame) bool {
    return setting(fr).len != 0;
}

/// Opens the crash dump `path` with the project's adapter.
pub fn openDump(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error!void {
    fr.debugger.launch_error.clearRetainingCapacity();
    try start(fr, arena, .{ .dump = path });
}

/// The command line of RIPTIDE's own adapter, given the folders that
/// RIPTIDE's engine finds PDBs in, in `arena`; empty where this program's
/// path is not known. It fetches nothing.
fn ownCommand(fr: *const Frame, arena: Allocator) Allocator.Error![]const []const u8 {
    const own = fr.debugger.dap.own;
    if (own.exe.len == 0) return &.{};
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ own.exe, "dap", debug.dap.adapters.dbgeng });
    for (fr.symbols.value.path) |p| {
        if (p.len != 0 and !debug.info.symbols.isServer(p)) try argv.appendSlice(arena, &.{ "--symbols", p });
    }
    if (own.symbols_dir.len != 0) try argv.appendSlice(arena, &.{ "--symbols", own.symbols_dir });
    return argv.items;
}

/// Whether the debugger goes through an adapter: a session of one goes on,
/// or one is set and the engine debugs nothing.
pub fn inUse(fr: *const Frame) bool {
    return fr.debugger.dap.session != null or (setting(fr).len != 0 and !fr.debugger.active());
}

/// The sessions' events since the last call, in `arena`, kept as the
/// engine's are.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error![]const Event {
    const d = &fr.debugger;
    if (d.dap.session == null) return &.{};
    const evs = try dap_group.poll(d, arena);
    if (d.dap.session) |s| try fillStack(d, s);
    try listEntities(d);
    if (d.dap.session == null) {
        if (d.dap.relaunch) |into| try d.push(if (into) .launch_and_step_into else .launch_and_run);
        d.dap.relaunch = null;
    }
    return evs;
}

/// The commands queued, done through the sessions; the project's
/// breakpoints given to them, the watches and the views' thread and frame
/// to the one shown.
pub fn tick(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    dap_group.follow(d);
    // the run is of the thread selected, where one is
    if (d.run_to_line == 0 and d.run_to_vaddr == 0) d.dap.run_to = 0 else if (d.stopped != null) if (d.dap.session) |s| {
        d.dap.run_to = s.number;
    };
    // before a run, so that it stops at them
    try giveBreakpoints(fr, arena);
    var i: usize = 0;
    while (i < d.cmds.items.len) : (i += 1) try run(fr, arena, d.cmds.items[i]);
    d.cmds.clearRetainingCapacity();
    d.deferred.clearRetainingCapacity();
    const s = d.dap.session orelse {
        // nothing was started to run to it
        if (!d.launch_after_build) d.endRunTo();
        return;
    };
    try giveBreakpoints(fr, arena);
    if (fr.projects.current) |*p| try s.setWatches(p.settings.debugging.watches.items);
    if (d.stopped) |st| if (s.threadOf(st.thread)) |t| try s.selectThread(t);
    if (d.stack.done) try s.selectFrame(d.stack.selected);
}

fn giveBreakpoints(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const link = &fr.debugger.dap;
    if (link.members.items.len == 0) return;
    const all = try breakpointsOf(fr, arena);
    // the one a run goes to is the last
    const own = if (all.len != 0 and all[all.len - 1].number == 0) all[0 .. all.len - 1] else all;
    for (link.members.items) |m| {
        try m.session.setBreakpoints(if (link.run_to == 0 or link.run_to == m.session.number) all else own);
    }
}

/// Set Next Statement: the stopped thread moved to line `line` of `file`
/// (absolute); what the status says where it cannot be.
pub fn setNext(fr: *Frame, file: []const u8, line: u32) Allocator.Error!?[]const u8 {
    const s = live(&fr.debugger) orelse return "Must have a selected thread to set its next statement.";
    if (!s.isStopped()) return "Must halt before setting the next statement.";
    if (!s.caps.goto_targets) return "The debug adapter does not set the next statement";
    try s.setNext(file, line);
    return null;
}

/// Restart Frame: the frame selected begun again; what the status says
/// where it cannot be.
pub fn restartFrame(fr: *Frame) Allocator.Error!?[]const u8 {
    const s = live(&fr.debugger) orelse return "Nothing is stopped";
    if (!s.isStopped()) return "Must halt before leaving a frame.";
    if (!s.caps.restart_frame) return "The debug adapter does not restart a frame";
    return if (try s.restartFrame()) null else "The call stack is not there yet";
}

/// Asks for the calls of the selected frame's line, which
/// `step_into_function.poll` goes on with; what the status says where they
/// cannot be.
pub fn askStepInTargets(fr: *Frame) Allocator.Error!?[]const u8 {
    const s = live(&fr.debugger) orelse return "Nothing is stopped";
    if (!s.isStopped()) return "Must halt before stepping into a function.";
    if (!s.caps.step_in_targets) return "The debug adapter does not say the calls of a line";
    return if (try s.askStepInTargets()) null else "The call stack is not there yet";
}

/// Steps into the call `target` of those the adapter gave.
pub fn stepInTarget(fr: *Frame, target: i64) Allocator.Error!?[]const u8 {
    const s = live(&fr.debugger) orelse return "Nothing is stopped";
    if (!s.isStopped()) return "Must halt before stepping into a function.";
    try dap_group.goOn(&fr.debugger, .{ .kind = .into, .target = target });
    return null;
}

/// Whether the adapter of the session shown says it does `what`.
pub fn can(fr: *const Frame, comptime what: []const u8) bool {
    const s = fr.debugger.dap.session orelse return false;
    return @field(s.caps, what);
}

/// The session shown, where it has not begun to end.
fn live(d: *Debugger) ?*Session {
    const s = d.dap.session orelse return null;
    return if (dap_group.isLive(s)) s else null;
}

fn run(fr: *Frame, arena: Allocator, cmd: Debugger.Cmd) Allocator.Error!void {
    const d = &fr.debugger;
    const there = d.dap.anyLive();
    switch (cmd) {
        .launch_and_run, .launch_and_step_into => try launch(fr, arena, cmd == .launch_and_step_into),
        .kill_all => try dap_group.kill(d),
        .run => if (there) try dap_group.goOn(d, null) else try launch(fr, arena, false),
        .@"continue", .continue_with_exception => try dap_group.goOn(d, null),
        .restart => if (there) {
            d.dap.relaunch = false;
            for (d.dap.members.items) |m| if (dap_group.isLive(m.session)) try m.session.kill();
        } else try launch(fr, arena, false),
        .halt => try dap_group.halt(d),
        .soft_halt_refresh => {},
        .step_into, .step_over => if (there) {
            try dap_group.goOn(d, .{ .kind = if (cmd == .step_into) .into else .over, .by_instruction = d.prefer_disasm });
        } else try launch(fr, arena, true),
        // `stepInTarget`'s through an adapter
        .step_into_call => {},
        .step_into_inst => try dap_group.goOn(d, .{ .kind = .into, .by_instruction = true }),
        .step_over_inst => try dap_group.goOn(d, .{ .kind = .over, .by_instruction = true }),
        .step_into_line => try dap_group.goOn(d, .{ .kind = .into }),
        .step_over_line => try dap_group.goOn(d, .{ .kind = .over }),
        .step_out, .step_to_exit => try dap_group.goOn(d, .{ .kind = .out }),
    }
}

/// Whether a debuggee can be let go.
pub fn canDetach(fr: *const Frame) bool {
    for (fr.debugger.dap.members.items) |m| if (m.session.canDetach()) return true;
    return false;
}

/// The session Detach is of: number `number`, else the stopped thread's,
/// else the only one; null where it is to be asked.
pub fn toDetach(fr: *const Frame, number: ?u32) ?*Session {
    const link = &fr.debugger.dap;
    const stopped = if (fr.debugger.stopped) |st| link.of(st.process) else null;
    if (number == null) if (stopped) |s| if (s.canDetach()) return s;
    var only: ?*Session = null;
    for (link.members.items) |m| {
        if (!m.session.canDetach()) continue;
        if (number) |n| {
            if (m.session.number == n) return m.session;
        } else {
            if (only != null) return null;
            only = m.session;
        }
    }
    return only;
}

/// Lets the debuggee of `s` go on by itself, and ends the session.
pub fn detach(fr: *Frame, s: *Session) Allocator.Error!void {
    try dap_group.detach(&fr.debugger.dap, s);
}

/// Starts a session of the adapter for the process `pid`, which runs the
/// program `name`; its path is had from the target of that name.
pub fn attach(fr: *Frame, arena: Allocator, pid: u32, name: []const u8) Allocator.Error!void {
    const p = if (fr.projects.current) |*p| p else return;
    var program = name;
    for (p.settings.debugging.targets.items) |t| {
        const exe = std.mem.trim(u8, t.executable, " \t");
        if (std.ascii.eqlIgnoreCase(std.Io.Dir.path.basename(exe), name)) program = try project.debugging.absolute(arena, p.root, exe);
    }
    fr.debugger.launch_error.clearRetainingCapacity();
    try start(fr, arena, .{ .attach = .{ .process = pid, .program = program } });
}

/// Starts a session of the adapter for each target to launch, beside those
/// that go on, which run on with it; where all are ending, their end is
/// waited for.
fn launch(fr: *Frame, arena: Allocator, into: bool) Allocator.Error!void {
    const d = &fr.debugger;
    if (d.dap.session != null and !d.dap.anyLive()) {
        d.dap.relaunch = into;
        return;
    }
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else return;
    const list = Debugger.launchable(try commands.targetsOf(fr, arena, p.settings.debugging.targets.items));
    if (list.len == 0) return fr.setStatus("No target to run: add one (Add Target), or enable one in Targets");
    const any_enabled = for (list) |t| {
        if (t.enabled) break true;
    } else false;
    d.launch_error.clearRetainingCapacity();
    d.dap.relaunch = null;
    if (d.dap.session != null) try dap_group.goOn(d, null);
    for (list) |t| {
        if (any_enabled and !t.enabled) continue;
        if (t.gdb.len != 0) {
            fr.setStatus("A target with gdb is debugged by RIPTIDE's own engine: take debug_adapter out of the project's settings");
            continue;
        }
        try launchTarget(fr, arena, try fr.projects.absolute(arena, io, p.root), t, into);
    }
}

fn launchTarget(fr: *Frame, arena: Allocator, root: []const u8, t: project.debugging.Target, into: bool) Allocator.Error!void {
    var args: std.ArrayList([]const u8) = .empty;
    try Debugger.splitArgs(arena, &args, std.mem.trim(u8, t.arguments, " \t"));
    const wd = std.mem.trim(u8, t.working_directory, " \t");
    try start(fr, arena, .{ .launch = .{
        .program = try project.debugging.absolute(arena, root, std.mem.trim(u8, t.executable, " \t")),
        .args = args.items,
        .cwd = if (wd.len != 0) try project.debugging.absolute(arena, root, wd) else root,
        .stop_on_entry = into,
        .new_console = t.console == .new,
        .extra = t.launch_arguments,
        .env = t.environment,
    } });
    if (t.console == .output) try beside_terminal.showOutput(fr);
}

/// Starts the project's adapter to debug `what`.
fn start(fr: *Frame, arena: Allocator, what: Session.What) Allocator.Error!void {
    const d = &fr.debugger;
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else return;
    const root = try fr.projects.absolute(arena, io, p.root);
    const argv = if (isOwn(fr)) try ownCommand(fr, arena) else try command(arena, setting(fr), root);
    if (argv.len == 0) return fr.setStatus("The debug adapter was not started: its program is not known");
    try d.dap.reserve();
    const s = Session.start(d.gpa, io, argv, root, what, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoCrashDumps => return fr.setStatus("The project's debug adapter opens no crash dumps: Open Crash Dump with RIPTIDE's Engine does"),
        error.BadExtraArguments => return fr.setStatus("Not started: the target's launch_arguments are not a JSON object"),
        else => return fr.setStatus("The debug adapter was not started: no thread could be started for it"),
    };
    d.dap.add(s);
}

/// The command line `text` of an adapter in the project `root`, in `arena`.
fn command(arena: Allocator, text: []const u8, root: []const u8) Allocator.Error![]const []const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    try Debugger.splitArgs(arena, &argv, text);
    if (argv.items.len == 0) return &.{};
    for (argv.items) |*x| x.* = unquoted(x.*);
    // a path of the project's, else a program on `PATH`
    if (std.mem.findAny(u8, argv.items[0], "/\\") != null) argv.items[0] = try project.debugging.absolute(arena, root, argv.items[0]);
    return argv.items;
}

/// `text` without the quotes around it.
fn unquoted(text: []const u8) []const u8 {
    if (text.len >= 2 and text[0] == '"' and text[text.len - 1] == '"') return text[1 .. text.len - 1];
    return text;
}

/// The project's enabled breakpoints, by their numbers from 1, their files
/// absolute and their lines as built; one at an address that is no number is on a function. The
/// line or address a run goes to is another, of no number, unless one that
/// always stops is there.
fn breakpointsOf(fr: *Frame, arena: Allocator) Allocator.Error![]const Session.Breakpoint {
    const p = if (fr.projects.current) |*p| p else return &.{};
    const d = &fr.debugger;
    var out: std.ArrayList(Session.Breakpoint) = .empty;
    var run_to: ?Session.Breakpoint = null;
    if (d.run_to_line != 0) {
        run_to = .{ .file = d.run_to_file.items, .line = d.run_to_line, .number = 0 };
    } else if (d.run_to_vaddr != 0) {
        run_to = .{ .function = try arena.print("0x{x}", .{d.run_to_vaddr}), .number = 0 };
    }
    for (p.settings.debugging.breakpoints.items, 0..) |b, i| {
        // data breakpoints and those on a module are the engine's alone (#695, #871)
        if (!b.enabled or b.module.len != 0 or b.break_on_write or b.break_on_read or b.break_on_execute) continue;
        const file = if (b.file.len != 0) try project.debugging.absolute(arena, p.root, b.file) else "";
        try out.append(arena, .{
            .file = if (file.len != 0) try spelled(arena, out.items, file) else "",
            .line = try d.lines.toBuilt(fr, file, b.line),
            .function = if (b.file.len == 0) std.mem.trim(u8, b.address, " \t") else "",
            .condition = b.condition,
            .ignore_hits = b.ignore_hits,
            .log_message = b.log_message,
            .number = i + 1,
        });
        const x = out.items[out.items.len - 1];
        if (run_to) |*to| {
            if (to.file.len != 0) to.file = try spelled(arena, &.{x}, to.file);
            if (x.file.len != 0 and x.line == to.line and x.condition.len == 0 and std.mem.eql(u8, x.file, to.file)) run_to = null;
        }
    }
    if (run_to) |b| try out.append(arena, b);
    return out.items;
}

/// `file` as `list` spells it, if it does: an adapter given a file's
/// breakpoints under two spellings may keep the last only.
fn spelled(arena: Allocator, list: []const Session.Breakpoint, file: []const u8) Allocator.Error![]const u8 {
    const want = try project.debugging.normalized(arena, "", file);
    for (list) |b| {
        if (b.file.len != 0 and std.mem.eql(u8, try project.debugging.normalized(arena, "", b.file), want)) return b.file;
    }
    return file;
}

/// The stopped thread's call stack, once the session has it, as the
/// engine's frames; its first frame's line gone to after a stop.
fn fillStack(d: *Debugger, s: *Session) Allocator.Error!void {
    const st = &(d.stopped orelse return);
    if (d.stack.done or !s.framesReady()) return;
    if (s.threadOf(st.thread) == null or s.threadOf(st.thread) != s.frames_thread) return;
    const a = d.stack.arena.allocator();
    const rows = try a.alloc(frames.Row, s.frames.len);
    for (rows, s.frames) |*r, f| {
        const vaddr = if (f.instruction_pointer) |ip| dap_types.address(ip) orelse 0 else 0;
        var regs = std.mem.zeroes(frames.RegBlock);
        regs.rip = vaddr;
        r.* = .{
            .place = .{
                .file = if (f.source) |src| try a.dupe(u8, src.path) else "",
                .line = if (f.source != null) std.math.cast(u32, f.line) orelse 0 else 0,
                .procedure = try a.dupe(u8, f.name),
                .module = try a.dupe(u8, moduleName(s, f.module)),
            },
            .vaddr = vaddr,
            .regs = regs,
        };
    }
    d.stack.rows = rows;
    d.stack.done = true;
    d.stack.selected = 0;
    d.tables.evaluator.invalidate();
    if (rows.len != 0) st.vaddr = rows[0].vaddr;
    if (!d.place_pending) return;
    d.place_pending = false;
    if (rows.len == 0 or rows[0].place.line == 0) {
        d.place_quiet = false;
        return;
    }
    const sa = d.stop_arena.allocator();
    const top = rows[0].place;
    st.place = .{ .file = try sa.dupe(u8, top.file), .line = top.line, .procedure = try sa.dupe(u8, top.procedure), .module = try sa.dupe(u8, top.module) };
    d.place_new = true;
}

/// The name of the module the adapter calls `id`.
fn moduleName(s: *const Session, id: ?dap_types.ModuleId) []const u8 {
    const want = id orelse return "";
    // gdb names a module by its path
    for (s.modules.items) |m| if (m.id.eql(want)) return std.Io.Dir.path.basename(m.name);
    return switch (want) {
        .string => |t| std.Io.Dir.path.basename(t),
        .number => "",
    };
}

/// The debuggees, their threads and modules, as the lists show them.
fn listEntities(d: *Debugger) Allocator.Error!void {
    _ = d.dap.arena.reset(.retain_capacity);
    d.entities = &.{};
    var out: std.ArrayList(snapshot.Entity) = .empty;
    for (d.dap.members.items) |m| try addEntities(d.dap.arena.allocator(), &out, m.session);
    d.entities = out.items;
}

fn addEntities(a: Allocator, out: *std.ArrayList(snapshot.Entity), s: *const Session) Allocator.Error!void {
    if (!s.begun or s.finished) return;
    const p = s.processHandle();
    try out.append(a, .{ .schema = .process, .handle = p, .process = p, .os_id = s.process_id, .name = std.Io.Dir.path.basename(s.program) });
    for (s.threads) |t| try out.append(a, .{ .schema = .thread, .handle = s.threadHandle(t.id), .process = p, .os_id = @bitCast(t.id), .name = t.name });
    for (s.modules.items, 0..) |m, i| try out.append(a, .{
        .schema = .module,
        .handle = s.moduleHandle(i),
        .process = p,
        .name = m.path orelse m.name,
        .dbg_path = m.symbol_file orelse "",
        .dbg_state = symbolState(m.symbol_status),
    });
}

/// A module's debug info, as the adapter's words for it say.
fn symbolState(status: ?[]const u8) debug.info.DebugInfo.LoadState {
    const text = status orelse return .closed;
    if (std.ascii.findIgnoreCase(text, "not") != null or std.ascii.findIgnoreCase(text, "no ") != null) return .missing;
    if (std.ascii.findIgnoreCase(text, "loaded") != null) return .loaded;
    return .closed;
}
