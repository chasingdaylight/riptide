//! The interface's side of the debugger's engine: the engine's commands
//! made messages for the control thread, the control thread's events taken
//! each frame, and what they say kept: whether the debuggees run, how many
//! there are, the last stop and where its thread is. Ported from the RAD
//! Debugger's `dbg_engine/dbg_engine_user.c` (`d_tick`: its sync with the
//! control thread, the parameter hash that halts a run to refresh it, the
//! top-level commands and the messages sent, a halt first while a run goes
//! on) at d33d0a49 (MIT; Epic Games Tools), for the commands RIPTIDE has.
// cspell:ignore vaddr Wyhash

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const project = @import("../../project/__root__.zig");
const Engine = @import("Engine.zig");
const frames = @import("frames.zig");
const place_mod = @import("place.zig");
const Tables = @import("watch/Tables.zig");

const Allocator = std.mem.Allocator;
const dbg_engine = debug.engine;
const Event = dbg_engine.Event;
const Msg = dbg_engine.Msg;
const Target = project.debugging.Target;

const Debugger = @This();

/// `D_CmdKind`, for what RIPTIDE has.
pub const Cmd = enum { run, launch_and_run, kill_all, restart, halt, @"continue", soft_halt_refresh };

/// What the commands are run with: the project's targets, its enabled
/// breakpoints made the engine's, and the folder a relative path is from.
pub const Inputs = struct {
    targets: []const Target = &.{},
    breakpoints: []const dbg_engine.Breakpoint = &.{},
    folder: []const u8 = "",
};

/// The thread the stop is about, and where it is.
pub const Stopped = struct {
    thread: dbg_engine.Handle,
    process: dbg_engine.Handle,
    vaddr: u64,
    place: ?place_mod.Place = null,
};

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
/// The processes the events have started and not ended.
processes: u32 = 0,
/// The last stop, its string in `stop_arena`.
last_stop: ?Event = null,
/// The thread of the last stop that was not a finish, and its place.
stopped: ?Stopped = null,
/// Set while `stopped`'s place waits for its debug info.
place_pending: bool = false,
/// Set when that place is found, for the window to go there once.
place_new: bool = false,
/// That place is a thread's selected, not a stop: the status stays.
place_quiet: bool = false,
stop_arena: std.heap.ArenaAllocator,
/// The stopped thread's call stack, and the frame selected (#251).
stack: frames.Stack,
/// The watch tables' evaluator and expansions.
tables: Tables,
/// The hash of the breakpoints the last run was sent with.
run_hash: u64 = 0,
/// What the last launch that failed said; cleared at each launch.
launch_error: std.ArrayList(u8) = .empty,
/// `run_to_line`: the file and line the run goes to, with a breakpoint
/// for the selected thread alone, until the next stop.
run_to_file: std.ArrayList(u8) = .empty,
run_to_line: u32 = 0,
/// A launch waits for the build to end well.
launch_after_build: bool = false,

pub fn init(gpa: Allocator) Debugger {
    return .{ .gpa = gpa, .msg_arena = .init(gpa), .stop_arena = .init(gpa), .stack = .init(gpa), .tables = .init(gpa) };
}

pub fn deinit(self: *Debugger) void {
    // what the evaluator holds of the engine's caches goes first
    self.tables.deinit();
    if (self.engine) |*e| e.stop();
    self.cmds.deinit(self.gpa);
    self.msgs.deinit(self.gpa);
    self.msg_arena.deinit();
    self.stop_arena.deinit();
    self.stack.deinit();
    self.launch_error.deinit(self.gpa);
    self.run_to_file.deinit(self.gpa);
}

pub fn push(self: *Debugger, cmd: Cmd) Allocator.Error!void {
    try self.cmds.append(self.gpa, cmd);
}

/// Whether a debuggee is there: started and not yet ended.
pub fn active(self: *const Debugger) bool {
    return self.processes != 0 or self.running;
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
        h.update(b.condition);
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
    var no_target = false;
    if (self.running and hashBreakpoints(in.breakpoints) != self.run_hash) try self.push(.soft_halt_refresh);
    const a = self.msg_arena.allocator();
    var i: usize = 0;
    while (i < self.cmds.items.len) : (i += 1) {
        const cmd = self.cmds.items[i];
        var need_run = false;
        switch (cmd) {
            .launch_and_run => {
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
            },
            .kill_all => try self.msgs.append(self.gpa, .{ .kind = .kill_all, .exit_code = 1, .msg_id = self.newId() }),
            .@"continue" => need_run = self.processes != 0,
            .halt => if (self.running) self.halt(),
            .soft_halt_refresh => need_run = self.running,
            .run => if (self.processes != 0) {
                try self.push(.@"continue");
            } else if (!self.running) try self.push(.launch_and_run),
            .restart => {
                if (self.processes != 0) try self.push(.kill_all);
                try self.push(.launch_and_run);
            },
        }
        if (need_run) {
            self.run_hash = hashBreakpoints(in.breakpoints);
            // kept until sent, which may be after the caller's arena is gone
            const extra: usize = if (self.run_to_line != 0) 1 else 0;
            const bps = try a.alloc(dbg_engine.Breakpoint, in.breakpoints.len + extra);
            for (bps[0..in.breakpoints.len], in.breakpoints) |*d, b| {
                d.* = b;
                d.file_path = try a.dupe(u8, b.file_path);
                d.vaddr_expr = try a.dupe(u8, b.vaddr_expr);
                d.condition = try a.dupe(u8, b.condition);
            }
            // `run_extra_bps` of `D_CmdKind_RunToLine`
            if (extra != 0) bps[bps.len - 1] = .{
                .flags = .{ .break_selected_thread_only = true },
                .file_path = try a.dupe(u8, self.run_to_file.items),
                .line = self.run_to_line,
            };
            const thread: dbg_engine.Handle = if (self.stopped) |s| s.thread else .zero;
            try self.msgs.append(self.gpa, .{ .kind = .run, .msg_id = self.newId(), .user_bps = bps, .entity = thread });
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
/// folder, else `folder`; without a console window, in the engine's job.
fn launchMsg(self: *Debugger, a: Allocator, t: Target, folder: []const u8) Allocator.Error!Msg {
    var argv: std.ArrayList([]const u8) = .empty;
    const exe = std.mem.trim(u8, t.executable, " \t");
    try argv.append(a, try project.debugging.absolute(a, folder, exe));
    const args = std.mem.trim(u8, t.arguments, " \t");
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
    const wd = std.mem.trim(u8, t.working_directory, " \t");
    const entry = std.mem.trim(u8, t.entry_point, " \t");
    const entries: []const []const u8 = if (entry.len == 0) &.{} else try a.dupe([]const u8, &.{try a.dupe(u8, entry)});
    return .{
        .kind = .launch,
        .msg_id = self.newId(),
        .cmd_line = argv.items,
        .path = if (wd.len != 0) try project.debugging.absolute(a, folder, wd) else try a.dupe(u8, folder),
        .entry_points = entries,
        .env_inherit = true,
        .no_window = true,
        .job = if (self.engine) |e| e.job else null,
    };
}

/// `run_to_line`: the next run, or launch and run, goes to line `line` of
/// `file` (absolute), with a breakpoint there for the selected thread
/// alone until the next stop.
pub fn setRunTo(self: *Debugger, file: []const u8, line: u32) Allocator.Error!void {
    self.run_to_file.clearRetainingCapacity();
    try self.run_to_file.appendSlice(self.gpa, file);
    self.run_to_line = line;
}

/// The run to a line is over.
fn endRunTo(self: *Debugger) void {
    self.run_to_file.clearRetainingCapacity();
    self.run_to_line = 0;
}

/// `d_halt`: the debuggees stop where they are; nothing without an engine.
fn halt(self: *Debugger) void {
    const e = self.engine orelse return;
    _ = e.ctrl.dmn.halt(0, 0);
}

/// `select_thread`, while stopped: the views follow `thread` of `process`,
/// its first frame selected, its line gone to once found.
pub fn selectThread(self: *Debugger, thread: dbg_engine.Handle, process: dbg_engine.Handle) Allocator.Error!void {
    const s = &(self.stopped orelse return);
    if (s.thread.eql(thread)) return;
    const rip = if (self.engine) |e| (try e.ctrl.regBlock(thread)).rip else 0;
    s.* = .{ .thread = thread, .process = process, .vaddr = rip };
    self.place_pending = true;
    self.place_quiet = true;
    self.stack.reset();
    self.tables.evaluator.invalidate();
}

/// `freeze_entity` and `thaw_entity` on a thread: a run going on is
/// halted for it and run again.
pub fn freeze(self: *Debugger, thread: dbg_engine.Handle, frozen: bool) Allocator.Error!void {
    try self.msgs.append(self.gpa, .{ .kind = if (frozen) .freeze_thread else .thaw_thread, .entity = thread, .msg_id = self.newId() });
    if (self.running) try self.push(.soft_halt_refresh);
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
    try self.resolvePlace();
    if (self.stopped) |s| if (self.engine) |*eng| if (!self.running) try self.stack.resolve(eng, s.process, s.thread);
    return evs;
}

/// `d_tick`'s sync: the events kept as state.
pub fn apply(self: *Debugger, evs: []const Event) Allocator.Error!void {
    for (evs) |ev| switch (ev.kind) {
        .started => {
            self.running = true;
            self.run_state = true;
            self.stack.clear();
        },
        .stopped => {
            self.running = false;
            self.run_state = false;
            self.soft_halt_issued = false;
            _ = self.stop_arena.reset(.retain_capacity);
            var copy = ev;
            copy.string = try self.stop_arena.allocator().dupe(u8, ev.string);
            self.last_stop = copy;
            self.stopped = null;
            self.place_pending = false;
            self.place_quiet = false;
            self.endRunTo();
            self.stack.clear();
            if (!ev.entity.isZero() and !ev.parent.isZero()) {
                self.stopped = .{ .thread = ev.entity, .process = ev.parent, .vaddr = ev.rip_vaddr };
                self.place_pending = true;
                self.stack.reset();
            }
        },
        .new_proc => {
            self.processes += 1;
            // something started: its end, not the failure, closes the run
            self.launch_error.clearRetainingCapacity();
        },
        .end_proc => {
            self.processes -|= 1;
            if (self.processes == 0) {
                self.endRunTo();
                self.stopped = null;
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
        .none => self.place_pending = false,
    }
}
