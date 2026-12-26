//! The interface's side of the debugger's engine: the engine's commands
//! made messages for the control thread, the control thread's events taken
//! each frame, and what they say kept: whether the debuggees run, how many
//! there are, the last stop and where its thread is. Ported from the RAD
//! Debugger's `dbg_engine/dbg_engine_user.c` (`d_tick`: its sync with the
//! control thread, the parameter hash that halts a run to refresh it, the
//! top-level commands and the messages sent, a halt first while a run goes
//! on) at d33d0a49 (MIT; Epic Games Tools), for the commands RIPTIDE has.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const project = @import("../../project/__root__.zig");
const Engine = @import("Engine.zig");
const dap_group = @import("dap_group.zig");
const frames = @import("frames.zig");
const RichHover = @import("RichHover.zig");
const place_mod = @import("place.zig");
const selection = @import("selection.zig");
const stepping = @import("stepping.zig");
const Lines = @import("text_lines.zig").Lines;
const MemorySearch = @import("memory/Search.zig");
const DisasmStore = @import("disasm/Store.zig");
const Tables = @import("watch/Tables.zig");
const snapshot = @import("snapshot.zig");

const Allocator = std.mem.Allocator;
const dbg_engine = debug.engine;
const Event = dbg_engine.Event;
const Msg = dbg_engine.Msg;
const Target = project.debugging.Target;

const Debugger = @This();

/// `D_CmdKind`, for what RIPTIDE has.
pub const Cmd = enum {
    run,
    launch_and_run,
    launch_and_step_into,
    kill_all,
    restart,
    halt,
    @"continue",
    /// `continue`, the program given the exception it is stopped at (#864).
    continue_with_exception,
    soft_halt_refresh,
    step_into,
    step_over,
    step_into_inst,
    step_over_inst,
    step_into_line,
    step_over_line,
    step_out,
    step_to_exit,
    /// Into the call at `into_call` of the thread's line (#868).
    step_into_call,
};

/// `D_RunKind`.
pub const RunKind = enum { run, single_step, step };

/// What the commands are run with: the project's targets, its enabled
/// breakpoints made the engine's, and the folder a relative path is from.
pub const Inputs = struct {
    targets: []const Target = &.{},
    breakpoints: []const dbg_engine.Breakpoint = &.{},
    folder: []const u8 = "",
    /// The codes whose first-chance exceptions stop the debuggees.
    exception_filters: dbg_engine.exception_codes.Filters = dbg_engine.exception_codes.defaults(),
    /// The user's and the project's.
    path_maps: []const project.path_maps.PathMap = &.{},
    /// What Step Into goes past, the user's and the project's.
    steps_past: []const dbg_engine.step_past.StepPast = &.{},
};

/// The thread the stop is about, and where it is.
pub const Stopped = struct {
    thread: dbg_engine.Handle,
    process: dbg_engine.Handle,
    vaddr: u64,
    place: ?place_mod.Place = null,
};

/// The most of `output` kept.
pub const max_output = 64 << 10;

gpa: Allocator,
/// None in tests that send nothing; the messages then wait in `msgs`.
engine: ?Engine = null,
cmds: std.ArrayList(Cmd) = .empty,
/// The messages not yet sent, in `msg_arena`.
msgs: std.ArrayList(Msg) = .empty,
msg_arena: std.heap.ArenaAllocator,
next_msg_id: dbg_engine.MsgId = 1,
/// `ctrl_is_running`: a run was sent and has not stopped.
running: bool = false,
/// `ctrl_thread_run_state`: the control thread said it started a run.
run_state: bool = false,
soft_halt_issued: bool = false,
/// The processes the events have started and not ended, the crash dumps
/// open among them.
processes: u32 = 0,
/// How many of them are crash dumps.
dumps: u32 = 0,
/// The last stop, its string in `stop_arena`.
last_stop: ?Event = null,
/// The thread of the last stop that was not a finish, and its place.
stopped: ?Stopped = null,
/// A stop named no thread: one is to be selected (`selection.zig`).
thread_wait: ?selection.Wait = null,
/// The messages of the last Attach and Detach, and whether they go on.
attach_id: dbg_engine.MsgId = 0,
attaching: bool = false,
detach_id: dbg_engine.MsgId = 0,
detaching: bool = false,
/// The message of the last crash dump opened, whether that goes on, and
/// its file.
dump_id: dbg_engine.MsgId = 0,
opening_dump: bool = false,
dump_path: std.ArrayList(u8) = .empty,
/// The breakpoints' and the program's lines on the texts edited (#674).
lines: Lines,
/// Set while `stopped`'s place waits for its debug info.
place_pending: bool = false,
/// Set when that place is found, for the window to go there once.
place_new: bool = false,
/// That place is a thread's selected, not a stop: the status stays.
place_quiet: bool = false,
/// A frame was selected with its thread: its line is gone to once the call
/// stack is found, not the thread's.
place_frame: bool = false,
/// A stop's address has no line, for the status bar to say where it is
/// once the call stack is there.
place_none: bool = false,
stop_arena: std.heap.ArenaAllocator,
/// The stopped thread's call stack, and the frame selected (#251).
stack: frames.Stack,
/// The watch tables' evaluator and expansions.
tables: Tables,
/// The search of the program's memory that goes on (#872).
memory_search: ?*MemorySearch = null,
/// The debuggee's bytes under the mouse, lit in the other views (#377).
rich_hover: RichHover = .{},
/// The hash of the breakpoints the last run was sent with.
run_hash: u64 = 0,
/// What the last launch that failed said; cleared at each launch.
launch_error: std.ArrayList(u8) = .empty,
/// `run_to_line`: the file and line the run goes to, with a breakpoint
/// for the selected thread alone, until the next stop.
run_to_file: std.ArrayList(u8) = .empty,
run_to_line: u32 = 0,
/// Or the address the run goes to, from the Disassembly view; 0 for none.
run_to_vaddr: u64 = 0,
/// A launch waits for the build to end well; `launch_into` stops it at
/// the entry point, for Step Into and Step Over.
launch_after_build: bool = false,
launch_into: bool = false,
/// The next launch is of this target alone, enabled or not.
launch_only: ?usize = null,
/// `ctrl_last_run_kind` and `ctrl_last_run_traps`, for a refresh.
last_run_kind: RunKind = .run,
last_run_traps: std.ArrayList(dbg_engine.Trap) = .empty,
/// Steps whose trap net was not read well, tried again at the next tick.
deferred: std.ArrayList(Cmd) = .empty,
step_retries: u8 = 0,
/// The line a Step Into began at, while it may go past a function (#867).
into: ?stepping.Into = null,
/// The call `step_into_call` goes into.
into_call: u64 = 0,
/// What the function that a step out leaves is to return, and once it has,
/// what it returned, until the next run (#866).
returns: ?dbg_engine.returned.Expected = null,
returned: ?dbg_engine.returned.Returned = null,
/// Step Into and Step Over go by instructions (`prefer_disasm`).
prefer_disasm: bool = false,
/// What the last command that could not run says, for the window to show.
user_error: ?[]const u8 = null,
/// The Disassembly tabs' disassemblies and text.
disasm: DisasmStore,
/// The last of what the debuggees wrote since the first of them started,
/// for the agents' tools (#462).
output: std.ArrayList(u8) = .empty,
/// Where there is no engine, the processes, threads and modules the lists
/// show: made up by tests.
entities: []const snapshot.Entity = &.{},
/// The sessions of a debug adapter, where the project names one (#261).
dap: dap_group.Link,

pub fn init(gpa: Allocator) Debugger {
    return .{ .gpa = gpa, .msg_arena = .init(gpa), .stop_arena = .init(gpa), .stack = .init(gpa), .tables = .init(gpa), .disasm = .init(gpa), .lines = .init(gpa), .dap = .init(gpa) };
}

pub fn deinit(self: *Debugger) void {
    self.endSearch();
    // what the evaluator holds of the engine's caches goes first
    self.tables.deinit();
    if (self.engine) |*e| e.stop();
    self.dap.deinit();
    self.cmds.deinit(self.gpa);
    self.msgs.deinit(self.gpa);
    self.msg_arena.deinit();
    self.stop_arena.deinit();
    self.stack.deinit();
    self.launch_error.deinit(self.gpa);
    self.dump_path.deinit(self.gpa);
    self.run_to_file.deinit(self.gpa);
    self.last_run_traps.deinit(self.gpa);
    self.deferred.deinit(self.gpa);
    self.disasm.deinit();
    self.lines.deinit();
    self.output.deinit(self.gpa);
}

/// Ends the search of the program's memory, if one goes on.
pub fn endSearch(self: *Debugger) void {
    const j = self.memory_search orelse return;
    self.memory_search = null;
    j.cancel();
    _ = j.finish();
}

pub fn push(self: *Debugger, cmd: Cmd) Allocator.Error!void {
    try self.cmds.append(self.gpa, cmd);
}

/// Whether a debuggee is there, started and not yet ended, or a debug
/// adapter.
pub fn active(self: *const Debugger) bool {
    return self.processes != 0 or self.running or self.waiting() or self.dap.session != null;
}

/// How many processes there are that are no crash dumps.
pub fn live(self: *const Debugger) u32 {
    return self.processes -| self.dumps;
}

/// Whether a process is being attached to or a crash dump opened.
pub fn waiting(self: *const Debugger) bool {
    return self.attaching or self.opening_dump;
}

/// Whether the thread selected is a crash dump's.
pub fn onDump(self: *const Debugger) bool {
    return if (self.stopped) |s| dbg_engine.isDump(s.thread) else false;
}

/// The targets `launch_and_run` starts: those enabled, or with none enabled
/// the only one; `d_tick` is given the enabled ones, and `run` with none
/// enabled launches a lone target.
pub fn launchable(targets: []const Target) []const Target {
    for (targets) |t| if (t.enabled) return targets;
    return if (targets.len == 1) targets else &.{};
}

/// Hashes the breakpoints a run is sent with (`ctrl_param_state_hash`).
fn hashBreakpoints(bps: []const dbg_engine.Breakpoint) u64 {
    var h: std.hash.Wyhash = .init(0);
    for (bps) |b| {
        h.update(std.mem.asBytes(&b.flags));
        h.update(b.file_path);
        h.update(std.mem.asBytes(&b.line));
        h.update(b.vaddr_expr);
        h.update(b.module);
        h.update(b.condition);
        h.update(std.mem.asBytes(&b.ignore_hits));
        h.update(b.log_message);
        h.update(std.mem.asBytes(&b.size));
    }
    return h.final();
}

pub const TickError = Allocator.Error || error{NoTarget};

/// `d_tick`'s top-level commands: each queued command becomes messages,
/// the commands it leads to after it; a run going on whose breakpoints
/// changed is refreshed. Returns `error.NoTarget` where a launch has no
/// target, after the other commands.
pub fn tick(self: *Debugger, in: Inputs) TickError!void {
    // the commands wait for the process attached to, or the dump
    if (self.waiting()) return;
    var no_target = false;
    if (try stepping.goPast(self, self.msg_arena.allocator(), in.steps_past)) |cmd| try self.push(cmd);
    if (self.running and hashBreakpoints(in.breakpoints) != self.run_hash) try self.push(.soft_halt_refresh);
    // the steps put off at the last tick, after this tick's commands
    try self.cmds.appendSlice(self.gpa, self.deferred.items);
    self.deferred.clearRetainingCapacity();
    const a = self.msg_arena.allocator();
    var i: usize = 0;
    while (i < self.cmds.items.len) : (i += 1) {
        const cmd = self.cmds.items[i];
        var need_run = false;
        var run: stepping.Run = .{};
        switch (cmd) {
            .launch_and_run, .launch_and_step_into => {
                self.launch_error.clearRetainingCapacity();
                var launched = false;
                const list = launchable(in.targets);
                const any_enabled = for (list) |t| {
                    if (t.enabled) break true;
                } else false;
                for (list) |t| {
                    if (any_enabled and !t.enabled) continue;
                    try self.msgs.append(self.gpa, try launchMsg(self, a, t, in.folder));
                    launched = true;
                }
                if (launched) need_run = true else no_target = true;
                run.flags.stop_on_entry_point = cmd == .launch_and_step_into;
            },
            .kill_all => try self.msgs.append(self.gpa, .{ .kind = .kill_all, .exit_code = 1, .msg_id = self.newId() }),
            .@"continue", .continue_with_exception => {
                need_run = self.live() != 0;
                run.flags.give_exception = cmd == .continue_with_exception;
                if (!need_run and self.dumps != 0) {
                    self.user_error = "Cannot run with only dump file threads.";
                    self.endRunTo();
                }
            },
            .halt => if (self.running) self.halt(),
            .soft_halt_refresh => if (self.running) {
                need_run = true;
                run.kind = self.last_run_kind;
                run.traps = self.last_run_traps.items;
            },
            .run => if (self.processes != 0) {
                try self.push(.@"continue");
            } else if (!self.running) try self.push(.launch_and_run),
            .restart => {
                if (self.processes != 0) try self.push(.kill_all);
                try self.push(.launch_and_run);
            },
            .step_into, .step_over => if (self.processes != 0) {
                try self.push(stepping.lineOrInst(cmd, self.prefer_disasm));
            } else if (!self.running) try self.push(.launch_and_step_into),
            .step_into_inst, .step_over_inst, .step_into_line, .step_over_line, .step_out, .step_to_exit, .step_into_call => switch (try stepping.plan(self, a, cmd, in.steps_past)) {
                .none => {},
                .run => |r| {
                    need_run = true;
                    run = r;
                },
                .retry => try self.deferred.append(self.gpa, cmd),
                .fail => |text| self.user_error = text,
            },
        }
        if (need_run) {
            self.run_hash = hashBreakpoints(in.breakpoints);
            // kept until sent, which may be after the caller's arena is gone
            const run_to = if (self.run_to_line != 0) try project.path_maps.sources(a, in.path_maps, try a.dupe(u8, self.run_to_file.items)) else if (self.run_to_vaddr != 0) &[_][]const u8{""} else &.{};
            const bps = try a.alloc(dbg_engine.Breakpoint, in.breakpoints.len + run_to.len);
            for (bps[0..in.breakpoints.len], in.breakpoints) |*d, b| {
                d.* = b;
                d.file_path = try a.dupe(u8, b.file_path);
                d.vaddr_expr = try a.dupe(u8, b.vaddr_expr);
                d.module = try a.dupe(u8, b.module);
                d.condition = try a.dupe(u8, b.condition);
                d.log_message = try a.dupe(u8, b.log_message);
            }
            // `run_extra_bps` of `D_CmdKind_RunToLine`
            for (bps[in.breakpoints.len..], run_to) |*d, file| d.* = .{
                .flags = .{ .break_selected_thread_only = true },
                .file_path = file,
                .line = self.run_to_line,
                .vaddr_expr = if (self.run_to_vaddr != 0) try a.print("0x{x}", .{self.run_to_vaddr}) else "",
            };
            const thread: dbg_engine.Handle = if (self.stopped) |s| s.thread else .zero;
            const process: dbg_engine.Handle = if (self.stopped) |s| s.process else .zero;
            const traps = try a.dupe(dbg_engine.Trap, run.traps);
            try self.msgs.append(self.gpa, .{
                .kind = if (run.kind == .single_step) .single_step else .run,
                .run_flags = run.flags,
                .msg_id = self.newId(),
                .user_bps = bps,
                .entity = thread,
                .parent = process,
                .traps = traps,
                .exception_filters = in.exception_filters,
            });
            if (cmd != .soft_halt_refresh) {
                self.returns = run.returns;
                try stepping.beginInto(self, a, cmd, in.steps_past);
            }
            self.last_run_kind = run.kind;
            self.last_run_traps.clearRetainingCapacity();
            try self.last_run_traps.appendSlice(self.gpa, traps);
            self.running = true;
        }
    }
    self.cmds.clearRetainingCapacity();
    if (no_target) {
        self.endRunTo();
        return error.NoTarget;
    }
}

fn newId(self: *Debugger) dbg_engine.MsgId {
    defer self.next_msg_id += 1;
    return self.next_msg_id;
}

/// The launch message of a target: its program and arguments, split at
/// spaces outside quotes as the reference splits them, in its working
/// folder, else `folder`; with the console the target asks for. One with a
/// gdb server is connected to there.
fn launchMsg(self: *Debugger, a: Allocator, t: Target, folder: []const u8) Allocator.Error!Msg {
    var argv: std.ArrayList([]const u8) = .empty;
    const exe = std.mem.trim(u8, t.executable, " \t");
    try argv.append(a, try project.debugging.absolute(a, folder, exe));
    try splitArgs(a, &argv, std.mem.trim(u8, t.arguments, " \t"));
    const wd = std.mem.trim(u8, t.working_directory, " \t");
    const entry = std.mem.trim(u8, t.entry_point, " \t");
    const entries: []const []const u8 = if (entry.len == 0) &.{} else try a.dupe([]const u8, &.{try a.dupe(u8, entry)});
    const server = std.mem.trim(u8, t.gdb, " \t");
    if (server.len != 0) return .{
        .kind = .connect,
        .msg_id = self.newId(),
        .cmd_line = argv.items,
        .entry_points = entries,
        .gdb = try a.dupe(u8, server),
        .load_offset = t.load_offset,
    };
    const run_in = if (wd.len != 0) try project.debugging.absolute(a, folder, wd) else try a.dupe(u8, folder);
    const stdin = std.mem.trim(u8, t.stdin_path, " \t");
    return .{
        .kind = .launch,
        .msg_id = self.newId(),
        .cmd_line = argv.items,
        .path = run_in,
        .stdin_path = if (stdin.len == 0 or t.console == .new) "" else try project.debugging.absolute(a, run_in, stdin),
        .entry_points = entries,
        .debug_subprocesses = t.debug_subprocesses,
        .env_inherit = true,
        .env = try environment(a, t.environment),
        .no_window = t.console != .new,
        .new_console = t.console == .new,
        .capture_output = t.console == .output,
        .job = if (self.engine) |e| e.launch_job else null,
    };
}

fn environment(a: Allocator, list: []const []const u8) Allocator.Error![]const []const u8 {
    const out = try a.alloc([]const u8, list.len);
    for (out, list) |*d, s| d.* = try a.dupe(u8, s);
    return out;
}

/// `args` split at spaces outside quotes, the quotes kept, each appended to
/// `argv` in `a`.
pub fn splitArgs(a: Allocator, argv: *std.ArrayList([]const u8), args: []const u8) Allocator.Error!void {
    var start: usize = 0;
    var quoted = false;
    for (0..args.len + 1) |idx| {
        const byte: u8 = if (idx < args.len) args[idx] else 0;
        if (byte == '"') quoted = !quoted;
        if (!quoted and (byte == 0 or std.ascii.isWhitespace(byte))) {
            if (idx > start) try argv.append(a, try a.dupe(u8, args[start..idx]));
            start = idx + 1;
        }
    }
}

/// `run_to_line`: the next run, or launch and run, goes to line `line` of
/// `file` (absolute), with a breakpoint there for the selected thread
/// alone until the next stop.
pub fn setRunTo(self: *Debugger, file: []const u8, line: u32) Allocator.Error!void {
    self.run_to_file.clearRetainingCapacity();
    try self.run_to_file.appendSlice(self.gpa, file);
    self.run_to_line = line;
    self.run_to_vaddr = 0;
}

/// `run_to_line` on an address: the next run goes to `vaddr`, with a
/// breakpoint there for the selected thread alone until the next stop.
pub fn setRunToAddress(self: *Debugger, vaddr: u64) void {
    self.run_to_file.clearRetainingCapacity();
    self.run_to_line = 0;
    self.run_to_vaddr = vaddr;
}

/// The run to a line is over.
pub fn endRunTo(self: *Debugger) void {
    self.run_to_file.clearRetainingCapacity();
    self.run_to_line = 0;
    self.run_to_vaddr = 0;
}

/// `d_halt`: the debuggees stop where they are; nothing without an engine.
fn halt(self: *Debugger) void {
    const e = self.engine orelse return;
    e.ctrl.halt();
}

/// `select_thread`, while stopped: the views follow `thread` of `process`,
/// its first frame selected, its line gone to once found.
pub fn selectThread(self: *Debugger, thread: dbg_engine.Handle, process: dbg_engine.Handle) Allocator.Error!void {
    const s = &(self.stopped orelse return);
    if (s.thread.eql(thread)) return;
    self.place_frame = false;
    // an adapter's thread's comes with its call stack
    const rip = if (self.dap.session != null) 0 else if (self.engine) |e| (try e.ctrl.regBlock(thread)).rip else 0;
    s.* = .{ .thread = thread, .process = process, .vaddr = rip };
    self.place_pending = true;
    self.place_quiet = true;
    self.stack.reset();
    self.tables.evaluator.invalidate();
}

/// `freeze_entity` and `thaw_entity` on a thread: a run going on is
/// halted for it and run again.
pub fn freeze(self: *Debugger, thread: dbg_engine.Handle, frozen: bool) Allocator.Error!void {
    if (self.dap.session != null) {
        self.user_error = "Threads are not frozen through a debug adapter";
        return;
    }
    try self.msgs.append(self.gpa, .{ .kind = if (frozen) .freeze_thread else .thaw_thread, .entity = thread, .msg_id = self.newId() });
    if (self.running) try self.push(.soft_halt_refresh);
}

/// `D_CmdKind_Attach`: attaches to the process `pid`, which runs the
/// program `name`; the debuggees are stopped after it.
pub fn attach(self: *Debugger, pid: u32, name: []const u8) Allocator.Error!void {
    self.launch_error.clearRetainingCapacity();
    self.attach_id = self.newId();
    try self.msgs.append(self.gpa, .{ .kind = .attach, .os_id = pid, .path = try self.msg_arena.allocator().dupe(u8, name), .msg_id = self.attach_id });
    self.attaching = true;
}

/// `D_CmdKind_Detach`: lets `process` go on by itself; the others are
/// stopped after it.
pub fn detach(self: *Debugger, process: dbg_engine.Handle) Allocator.Error!void {
    self.detach_id = self.newId();
    try self.msgs.append(self.gpa, .{ .kind = .detach, .entity = process, .msg_id = self.detach_id });
    self.detaching = true;
}

/// `D_CmdKind_OpenCrashDump`: opens the dump at `path`, its thread that
/// crashed selected; the debuggees are stopped after it.
pub fn openCrashDump(self: *Debugger, path: []const u8) Allocator.Error!void {
    self.launch_error.clearRetainingCapacity();
    self.dump_path.clearRetainingCapacity();
    try self.dump_path.appendSlice(self.gpa, path);
    self.dump_id = self.newId();
    try self.msgs.append(self.gpa, .{ .kind = .open_crash_dump, .path = try self.msg_arena.allocator().dupe(u8, path), .msg_id = self.dump_id });
    self.opening_dump = true;
}

/// Writes a crash dump of the stopped thread's process to the new file
/// `path`, with all its memory for `full`.
pub fn writeCrashDump(self: *Debugger, path: []const u8, full: bool) Allocator.Error!void {
    const s = self.stopped orelse return;
    try self.msgs.append(self.gpa, .{
        .kind = .write_crash_dump,
        .entity = s.thread,
        .parent = s.process,
        .path = try self.msg_arena.allocator().dupe(u8, path),
        .full_memory = full,
        .msg_id = self.newId(),
    });
}

/// `D_MsgKind_SetModuleDebugInfoPath`: `module`'s debug info is the file
/// at `path` from now on.
pub fn setModuleDebugInfoPath(self: *Debugger, module: dbg_engine.Handle, path: []const u8) Allocator.Error!void {
    const owned = try self.msg_arena.allocator().dupe(u8, path);
    try self.msgs.append(self.gpa, .{ .kind = .set_module_debug_info_path, .entity = module, .path = owned, .msg_id = self.newId() });
}

/// Sends the messages waiting, after halting a run going on so that the
/// control thread takes them; without an engine they wait.
pub fn flush(self: *Debugger) Allocator.Error!void {
    if (self.msgs.items.len == 0) return;
    const e = self.engine orelse return;
    if (!self.soft_halt_issued and self.run_state) {
        self.soft_halt_issued = true;
        self.halt();
    }
    try e.ctrl.pushMsgs(self.msgs.items);
    self.msgs.clearRetainingCapacity();
    _ = self.msg_arena.reset(.retain_capacity);
}

/// The control thread's events since the last call, in `arena`, applied.
pub fn poll(self: *Debugger, arena: Allocator) Allocator.Error![]const Event {
    const e = self.engine orelse return &.{};
    const evs = try e.ctrl.popEvents(arena);
    try self.apply(evs);
    try selection.resolve(self);
    try self.resolvePlace();
    try stepping.takeReturned(self, arena);
    if (self.stopped) |s| if (self.engine) |*eng| if (!self.running) try self.stack.resolve(eng, s.process, s.thread);
    return evs;
}

/// What a debuggee wrote, kept as its last `max_output` bytes.
pub fn wrote(self: *Debugger, bytes: []const u8) Allocator.Error!void {
    const tail = bytes[bytes.len -| max_output..];
    const keep = @min(self.output.items.len, max_output - tail.len);
    const old = self.output.items.len - keep;
    if (old != 0) {
        std.mem.copyForwards(u8, self.output.items[0..keep], self.output.items[old..]);
        self.output.shrinkRetainingCapacity(keep);
    }
    try self.output.appendSlice(self.gpa, tail);
}

/// `d_tick`'s sync: the events kept as state.
pub fn apply(self: *Debugger, evs: []const Event) Allocator.Error!void {
    for (evs) |ev| switch (ev.kind) {
        .started => {
            self.endSearch();
            self.running = true;
            self.run_state = true;
            self.returned = null;
            self.stack.clear();
            // a run to refresh keeps the thread it was sent for
            if (self.thread_wait) |w| self.stopped = w.prev;
            self.thread_wait = null;
        },
        .stopped => {
            const soft = self.soft_halt_issued;
            const prev = self.stopped;
            if (ev.msg_id == self.attach_id) self.attaching = false;
            if (ev.msg_id == self.detach_id) self.detaching = false;
            if (ev.msg_id == self.dump_id) self.opening_dump = false;
            self.running = false;
            self.run_state = false;
            self.soft_halt_issued = false;
            _ = self.stop_arena.reset(.retain_capacity);
            var copy = ev;
            copy.string = try self.stop_arena.allocator().dupe(u8, ev.string);
            copy.thrown = try ev.thrown.dupe(self.stop_arena.allocator());
            self.last_stop = copy;
            self.returned = null;
            if (!soft and ev.cause != .finished) {
                self.returns = null;
                self.into = null;
            }
            self.stopped = null;
            self.place_pending = false;
            self.place_none = false;
            self.place_quiet = false;
            self.place_frame = false;
            self.endRunTo();
            self.stack.clear();
            if (!ev.entity.isZero() and !ev.parent.isZero()) {
                self.stopped = .{ .thread = ev.entity, .process = ev.parent, .vaddr = ev.rip_vaddr };
                self.place_pending = true;
                self.stack.reset();
                self.thread_wait = null;
            } else if (self.processes != 0) {
                self.thread_wait = .after(prev orelse if (self.thread_wait) |w| w.prev else null, soft);
            }
        },
        .new_proc => {
            const dump = dbg_engine.isDump(ev.entity);
            if (!dump and self.live() == 0) self.output.clearRetainingCapacity();
            self.processes += 1;
            self.dumps += @intFromBool(dump);
            // something started: its end, not the failure, closes the run
            self.launch_error.clearRetainingCapacity();
        },
        .end_proc => {
            self.processes -|= 1;
            if (dbg_engine.isDump(ev.entity)) self.dumps -|= 1;
            const gone = if (self.stopped) |s| s.process.eql(ev.entity) else false;
            if (self.processes == 0) self.endRunTo();
            if (self.processes == 0 or gone) {
                self.stopped = null;
                self.thread_wait = null;
                self.stack.clear();
            }
        },
        // a launch's error carries its message's ID
        .@"error" => if (ev.msg_id != 0) {
            self.launch_error.clearRetainingCapacity();
            try self.launch_error.appendSlice(self.gpa, ev.string);
        },
        else => {},
    };
}

/// Looks up the stopped thread's line, once its debug info is there.
pub fn resolvePlace(self: *Debugger) Allocator.Error!void {
    if (!self.place_pending) return;
    const e = &(self.engine orelse return);
    const s = &(self.stopped orelse {
        self.place_pending = false;
        return;
    });
    switch (try place_mod.lookup(e, self.stop_arena.allocator(), s.process, s.vaddr)) {
        .found => |p| {
            s.place = p;
            self.place_new = true;
            self.place_pending = false;
        },
        .pending => {},
        .none => {
            self.place_pending = false;
            self.place_none = !self.place_quiet;
            self.place_quiet = false;
        },
    }
}
