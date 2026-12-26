//! One debugging session through a debug adapter (#261; design, "The
//! Debug Adapter Protocol"): the adapter started (`Adapter.zig`), asked to
//! initialize and to launch the target or attach to a process, given the breakpoints once it says
//! it is initialized, then run, stepped, paused and ended as the debugger's
//! commands ask. What it says comes out as the engine's events (`started`,
//! `stopped`, `new_proc`, `end_proc`, `output`, `error`), so that the window
//! takes them as it takes the engine's; at each stop the stopped thread's
//! call stack, the selected frame's scopes and variables, and the watches
//! there are asked for (`answers.zig`) and kept for the views (`Values`).
//! The adapter ending early ends the session, and says why.

const std = @import("std");
const rstd = @import("rstd");
const engine = @import("../engine/__root__.zig");
const image_arch = @import("../info/image_arch.zig");
const Process = @import("../../project/Process.zig");
const Adapter = @import("Adapter.zig");
const adapters = @import("adapters.zig");
const answers = @import("answers.zig");
const breakpoints = @import("breakpoints.zig");
const Memory = @import("Memory.zig");
const Values = @import("Values.zig");

const dap = rstd.dap;
const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const Io = std.Io;
const Handle = engine.Handle;
const Event = engine.Event;

const Session = @This();

/// What is launched, and how.
pub const Launch = adapters.Launch;

/// What is debugged: a program launched, a process that runs, or a crash
/// dump by its path.
pub const What = union(enum) { launch: Launch, attach: adapters.Attach, dump: []const u8 };

pub const Breakpoint = breakpoints.Breakpoint;

pub const State = enum {
    /// Asked to initialize and launch, not yet running.
    starting,
    running,
    stopped,
    /// Asked to end the debuggee, or ending after it.
    ending,
    ended,
};

pub const Step = enum { into, over, out };

/// What a request of the session's was for, by its `seq`.
pub const Purpose = union(enum) {
    initialize,
    launch,
    configuration_done,
    /// The breakpoints' numbers in the project, in the request's order.
    set_breakpoints: []const u64,
    run,
    pause,
    threads,
    /// The call stack of a thread.
    stack: i64,
    /// The scopes of the frame, as of the values' generation.
    scopes: Values.Ref,
    /// The children of an entry.
    children: Values.Ref,
    /// A watch's or a hover's value, into its entry.
    evaluate: Values.Ref,
    /// A value given.
    set,
    /// The places a thread can go to on a line.
    goto_targets: u64,
    goto,
    restart_frame,
    /// The calls of a frame's line, as of the stop.
    step_in_targets: u64,
    /// A page of memory.
    read_memory: Memory.Ref,
    write_memory,
    end,
};

const Asked = struct { seq: i64, purpose: Purpose };

gpa: Allocator,
io: Io,
adapter: *Adapter,
/// Its number among the sessions that go on together, from 1.
number: u32 = 1,
state: State = .starting,
caps: dap.types.Capabilities = .{},
/// How the adapter reads what the protocol leaves to it.
names: adapters.Names = adapters.default,
/// The program's path or name, and the arguments of `launch` or `attach`
/// in the adapter's words, in `launch_arena`.
program: []const u8,
arguments: std.json.Value,
launch_arena: std.heap.ArenaAllocator,
/// The debuggee ran before: it goes on when the session ends, unless it
/// is `killed`.
attached: bool = false,
/// What is debugged is a crash dump.
dump: bool = false,
/// The debuggee's process ID, once the adapter or Attach says it; else 0.
process_id: u32 = 0,
/// What its code is for, as the adapter says, else as its program's file
/// does.
arch: Arch = .x64,
killed: bool = false,
/// The debuggee was let go: it goes on when the session ends.
let_go: bool = false,
asked: std.ArrayList(Asked) = .empty,
/// What each request was for, kept until it is answered.
purpose_arena: std.heap.ArenaAllocator,
/// The events not yet taken, their strings in `events_arena`.
events: std.ArrayList(Event) = .empty,
events_arena: std.heap.ArenaAllocator,
/// Set once the adapter said it can be given breakpoints.
configured: bool = false,
launched: bool = false,
configuration_done: bool = false,
/// The debuggee is said to be there (`new_proc`).
begun: bool = false,
/// Its end was said (`end_proc`).
finished: bool = false,
exit_code: i64 = 0,
/// The breakpoints sent, by file, and the adapter's IDs of them.
bps: breakpoints.Sent,
/// The threads, the stopped thread's frames, in `stop_arena`.
stop_arena: std.heap.ArenaAllocator,
threads: []const dap.types.Thread = &.{},
thread: ?i64 = null,
/// The thread whose stack `frames` is.
frames_thread: ?i64 = null,
frames: []const dap.types.StackFrame = &.{},
frames_done: bool = false,
selected: usize = 0,
/// The stop waits for the threads, as the adapter named none.
stop_waits: bool = false,
stop: ?dap.events.Stopped = null,
pause_waits: bool = false,
/// A pause was asked for, and neither came nor failed yet.
pausing: bool = false,
/// The program was to stop at its entry point, and has not stopped yet.
entry_waits: bool = false,
/// `disconnect` was asked for.
disconnect_asked: bool = false,
values: Values,
memory: Memory,
/// The calls of the frame's line that can be stepped into, once asked for,
/// in `stop_arena`; new until they are taken.
step_targets: []const dap.types.StepInTarget = &.{},
step_targets_new: bool = false,
/// Counts the stops.
stops: u64 = 0,
/// The watch expressions as last given.
watch_texts: std.ArrayList([]u8) = .empty,
/// The modules the adapter told of, in `gpa`.
modules: std.ArrayList(dap.types.Module) = .empty,
module_arena: std.heap.ArenaAllocator,

pub const StartError = adapters.Error || std.Thread.SpawnError || error{
    /// The adapter opens no crash dumps.
    NoCrashDumps,
};

/// Starts the adapter `argv` in `cwd` to debug `what`.
pub fn start(gpa: Allocator, io: Io, argv: []const []const u8, cwd: []const u8, what: What, options: Process.Options) StartError!*Session {
    const self = try gpa.create(Session);
    errdefer gpa.destroy(self);
    self.* = .{
        .gpa = gpa,
        .io = io,
        .adapter = undefined,
        .program = "",
        .arguments = .null,
        .launch_arena = .init(gpa),
        .purpose_arena = .init(gpa),
        .events_arena = .init(gpa),
        .stop_arena = .init(gpa),
        .module_arena = .init(gpa),
        .values = .init(gpa),
        .memory = .init(gpa),
        .bps = .init(gpa),
    };
    errdefer self.freeAll();
    const a = self.launch_arena.allocator();
    const name = adapters.nameOf(argv);
    const names = adapters.namesOf(name);
    self.names = names;
    // only for this call, whose values are copied
    var inherited: std.process.Environ.Map = std.process.Environ.createMap(.{ .block = .global }, gpa) catch return error.OutOfMemory;
    defer inherited.deinit();
    // copied: what is given to an adapter outlives the caller's
    switch (what) {
        .launch => |launch| {
            var copy = launch;
            copy.program = try a.dupe(u8, launch.program);
            copy.cwd = try a.dupe(u8, launch.cwd);
            copy.extra = try a.dupe(u8, launch.extra);
            const args = try a.alloc([]const u8, launch.args.len);
            for (args, launch.args) |*d, s| d.* = try a.dupe(u8, s);
            copy.args = args;
            self.program = copy.program;
            self.entry_waits = launch.stop_on_entry;
            self.arguments = try adapters.launchArguments(a, names, copy, if (names.whole_env) &inherited else null);
        },
        .attach => |x| {
            self.attached = true;
            self.process_id = x.process;
            self.program = try a.dupe(u8, x.program);
            self.arguments = try adapters.attachArguments(a, .{ .process = x.process, .program = self.program });
        },
        .dump => |path| {
            self.dump = true;
            self.attached = names.dump == .core_file;
            self.program = try a.dupe(u8, path);
            self.arguments = try adapters.dumpArguments(a, names.dump, self.program);
        },
    }
    if (!self.dump) if (try image_arch.ofFile(gpa, io, self.program)) |x| {
        self.arch = x;
    };
    var with = options;
    if (with.env == null) with.env = try adapters.processEnvironment(a, names, &inherited);
    self.adapter = try Adapter.start(gpa, io, argv, cwd, with);
    errdefer self.adapter.finish();
    try self.ask(.initialize, try self.adapter.client.initialize(gpa, .{ .client_id = "riptide", .client_name = "RIPTIDE", .adapter_id = name }));
    return self;
}

/// Gives it another number, before its first event is taken.
pub fn setNumber(self: *Session, number: u32) void {
    self.number = number;
    // no two sessions' memory has one version
    self.memory.version = @as(u64, number) << 32;
}

/// The handle of the session's debuggee, as the views name it.
pub fn processHandle(self: *const Session) Handle {
    return .{ .index = self.number, .gen = 1 };
}

/// The handle the views name the adapter's thread `id` by.
pub fn threadHandle(self: *const Session, id: i64) Handle {
    return .{ .index = @truncate(@as(u64, @bitCast(id))), .gen = (self.number << 2) | 2 };
}

/// The handle the lists name module `i` by.
pub fn moduleHandle(self: *const Session, i: usize) Handle {
    return .{ .index = @intCast(i + 1), .gen = (self.number << 2) | 3 };
}

/// The adapter's thread a handle names, where it is this session's.
pub fn threadOf(self: *const Session, h: Handle) ?i64 {
    if (h.gen != (self.number << 2) | 2) return null;
    return @as(i32, @bitCast(h.index));
}

fn freeAll(self: *Session) void {
    self.launch_arena.deinit();
    self.asked.deinit(self.gpa);
    self.purpose_arena.deinit();
    self.events.deinit(self.gpa);
    self.events_arena.deinit();
    self.stop_arena.deinit();
    self.values.deinit();
    self.memory.deinit();
    for (self.watch_texts.items) |t| self.gpa.free(t);
    self.watch_texts.deinit(self.gpa);
    self.modules.deinit(self.gpa);
    self.module_arena.deinit();
    self.bps.deinit();
}

/// Ends the debuggee, or leaves one attached to, and the adapter as the
/// protocol asks, waiting two seconds at most, then ends the adapter's
/// process and frees it all.
pub fn finish(self: *Session) void {
    if (self.state != .ended and self.adapter.end == null) {
        self.disconnect() catch {};
        for (0..100) |_| {
            if (self.adapter.end != null or self.state == .ended) break;
            var scratch: std.heap.ArenaAllocator = .init(self.gpa);
            defer scratch.deinit();
            _ = self.poll(scratch.allocator()) catch break;
            self.io.sleep(.fromMilliseconds(20), .awake) catch {};
        }
    }
    self.adapter.finish();
    self.freeAll();
    self.gpa.destroy(self);
}

/// Sends the request `body`, kept as asked for `purpose`.
pub fn ask(self: *Session, purpose: Purpose, body: []u8) Allocator.Error!void {
    errdefer self.gpa.free(body);
    // the client numbered it as the last before its next
    const seq = self.adapter.client.nextSeq() - 1;
    try self.asked.append(self.gpa, .{ .seq = seq, .purpose = purpose });
    try self.adapter.send(body);
}

/// What request `seq` was for, forgotten.
pub fn purposeOf(self: *Session, seq: i64) ?Purpose {
    for (self.asked.items, 0..) |x, i| if (x.seq == seq) return self.asked.orderedRemove(i).purpose;
    return null;
}

pub fn purposeAllocator(self: *Session) Allocator {
    return self.purpose_arena.allocator();
}

/// Says `ev`, its string copied.
pub fn say(self: *Session, ev: Event) Allocator.Error!void {
    var copy = ev;
    copy.string = try self.events_arena.allocator().dupe(u8, ev.string);
    try self.events.append(self.gpa, copy);
}

/// What came since the last call, as the engine's events in `arena`.
pub fn poll(self: *Session, arena: Allocator) Allocator.Error![]const Event {
    for (try self.adapter.poll(arena)) |ev| try answers.handle(self, arena, ev);
    try self.askWanted();
    if (self.adapter.end) |end| if (self.state != .ended) try answers.adapterEnded(self, end);
    const out = try arena.alloc(Event, self.events.items.len);
    for (out, self.events.items) |*d, e| {
        d.* = e;
        d.string = try arena.dupe(u8, e.string);
    }
    self.events.clearRetainingCapacity();
    _ = self.events_arena.reset(.retain_capacity);
    if (self.asked.items.len == 0) _ = self.purpose_arena.reset(.retain_capacity);
    return out;
}

/// The children and the memory the views asked for, asked of the adapter,
/// after what they wrote.
fn askWanted(self: *Session) Allocator.Error!void {
    if (self.state != .stopped) return;
    const m = &self.memory;
    const c = &self.adapter.client;
    if (m.writes.items.len != 0) {
        for (m.writes.items) |w| {
            var buf: [24]u8 = undefined;
            const at = std.mem.print(&buf, "0x{x}", .{w.vaddr}) catch unreachable;
            try self.ask(.write_memory, try c.writeMemory(self.gpa, at, 0, w.data));
        }
        for (m.writes.items) |w| self.gpa.free(w.data);
        m.writes.clearRetainingCapacity();
    }
    for (m.wanted.items) |r| {
        var buf: [24]u8 = undefined;
        const at = std.mem.print(&buf, "0x{x}", .{r.page * Memory.page_size}) catch unreachable;
        try self.ask(.{ .read_memory = r }, try c.readMemory(self.gpa, at, 0, Memory.page_size));
    }
    m.wanted.clearRetainingCapacity();
    for (self.values.wanted.items) |id| {
        const e = self.values.get(id) orelse continue;
        try self.ask(.{ .children = self.values.ref(id) }, try self.adapter.client.variables(self.gpa, e.ref));
    }
    self.values.wanted.clearRetainingCapacity();
}

/// Whether the debuggee can be run or stepped.
pub fn isStopped(self: *const Session) bool {
    return self.state == .stopped;
}

/// The project's breakpoints, sent where they changed; nothing is sent
/// before the adapter can take them.
pub fn setBreakpoints(self: *Session, list: []const Breakpoint) Allocator.Error!void {
    if (self.state == .ending or self.state == .ended) return;
    try breakpoints.send(self, list);
}

/// The thread a run or step is of: the stopped one, else the first.
/// The thread a request that needs one is of.
pub fn runThread(self: *const Session) ?i64 {
    if (self.thread) |t| return t;
    return if (self.threads.len != 0) self.threads[0].id else null;
}

/// Lets the debuggee go on.
pub fn continueRun(self: *Session) Allocator.Error!void {
    if (self.state != .stopped) return;
    const t = self.runThread() orelse return;
    try self.ask(.run, try self.adapter.client.continueRun(self.gpa, t, false));
    try self.ran();
}

/// A step of the stopped thread, by lines or by instructions.
pub fn step(self: *Session, kind: Step, by_instruction: bool) Allocator.Error!void {
    if (self.state != .stopped) return;
    const t = self.runThread() orelse return;
    const g: dap.Client.Granularity = if (by_instruction) .instruction else .line;
    const c = &self.adapter.client;
    try self.ask(.run, try switch (kind) {
        .into => c.stepIn(self.gpa, t, g),
        .over => c.next(self.gpa, t, g),
        .out => c.stepOut(self.gpa, t, g),
    });
    try self.ran();
}

/// A step into the call `target` of `step_targets`.
pub fn stepInTarget(self: *Session, target: i64) Allocator.Error!void {
    if (self.state != .stopped) return;
    const t = self.runThread() orelse return;
    try self.ask(.run, try self.adapter.client.stepInTarget(self.gpa, t, target));
    try self.ran();
}

/// Asks for the selected frame's `step_targets`; false where there is none.
pub fn askStepInTargets(self: *Session) Allocator.Error!bool {
    if (!self.framesReady() or !self.caps.step_in_targets) return false;
    try self.ask(.{ .step_in_targets = self.stops }, try self.adapter.client.stepInTargets(self.gpa, self.frameId() orelse return false));
    return true;
}

fn ran(self: *Session) Allocator.Error!void {
    self.state = .running;
    try self.say(.{ .kind = .started });
}

/// Says its stop again.
pub fn sayStopped(self: *Session) Allocator.Error!void {
    if (self.state == .stopped) try self.say(answers.stoppedEvent(self));
}

/// Halts the debuggee where it is; asked for once.
pub fn pause(self: *Session) Allocator.Error!void {
    if (self.state != .running or self.pausing) return;
    self.pausing = true;
    const t = self.runThread() orelse {
        // the threads first, then the pause
        self.pause_waits = true;
        return self.ask(.threads, try self.adapter.client.threads(self.gpa));
    };
    try self.ask(.pause, try self.adapter.client.pause(self.gpa, t));
}

/// Ends the debuggee: `terminate` where the adapter has it, else
/// `disconnect`, which ends it; asked again while it ends, the adapter's
/// process is ended, as it may not answer.
pub fn kill(self: *Session) Allocator.Error!void {
    if (self.state == .ended) return;
    if (self.state == .ending) return self.adapter.process.stop();
    self.killed = true;
    if (self.caps.terminate and self.begun) {
        self.state = .ending;
        return self.ask(.end, try self.adapter.client.terminate(self.gpa));
    }
    try self.disconnect();
}

/// Whether the debuggee can be let go: one attached to, and one launched
/// where the adapter can leave it running.
pub fn canDetach(self: *const Session) bool {
    return self.begun and self.state != .ending and self.state != .ended and (self.attached or self.caps.terminate_debuggee);
}

/// Lets the debuggee go on by itself, where it can be, and ends the adapter.
pub fn detach(self: *Session) Allocator.Error!void {
    if (!self.canDetach()) return;
    self.let_go = true;
    try self.disconnect();
}

/// Asks the adapter to end itself and the debuggee, but one let go or
/// attached to that is not killed.
pub fn disconnect(self: *Session) Allocator.Error!void {
    if (self.state == .ended or self.disconnect_asked) return;
    self.disconnect_asked = true;
    self.state = .ending;
    try self.ask(.end, try self.adapter.client.disconnect(self.gpa, self.killed or !(self.attached or self.let_go)));
}

/// Selects the frame `i` of the stopped thread: its scopes and the
/// watches are asked for.
pub fn selectFrame(self: *Session, i: usize) Allocator.Error!void {
    if (self.state != .stopped or i >= self.frames.len or i == self.selected) return;
    self.selected = i;
    try answers.askFrame(self);
}

/// Selects `thread` while stopped: its call stack is asked for.
pub fn selectThread(self: *Session, thread: i64) Allocator.Error!void {
    if (self.state != .stopped or self.frames_thread == thread) return;
    self.thread = thread;
    try answers.askStack(self, thread);
}

/// Gives entry `id` the value `text`; false where the adapter cannot be
/// asked to.
pub fn setValue(self: *Session, id: Values.Id, text: []const u8) Allocator.Error!bool {
    if (self.state != .stopped) return false;
    const e = self.values.get(id) orelse return false;
    if (!self.values.canSet(e)) return false;
    const c = &self.adapter.client;
    try self.ask(.set, if (self.caps.set_variable and e.container != 0)
        try c.setVariable(self.gpa, e.container, e.name, text)
    else
        try c.setExpression(self.gpa, e.expr, text, self.frameId()));
    return true;
}

/// The local named `text`.
fn local(self: *const Session, text: []const u8) ?Values.Id {
    for (self.values.locals orelse return null) |id| {
        const e = self.values.get(id) orelse continue;
        if (std.mem.eql(u8, e.name, text)) return id;
    }
    return null;
}

/// Whether what `text` names in the selected frame can be given a value: by
/// the adapter as an expression, or as a local.
pub fn canSetExpression(self: *const Session, text: []const u8) bool {
    if (self.caps.set_expression) return true;
    const e = self.values.get(self.local(text) orelse return false) orelse return false;
    return self.values.canSet(e);
}

/// Gives what `text` names in the selected frame the value `value`; false
/// where the adapter cannot be asked to.
pub fn setExpression(self: *Session, text: []const u8, value: []const u8) Allocator.Error!bool {
    if (!self.framesReady()) return false;
    if (self.caps.set_expression) {
        try self.ask(.set, try self.adapter.client.setExpression(self.gpa, text, value, self.frameId()));
        return true;
    }
    return self.setValue(self.local(text) orelse return false, value);
}

/// The adapter's ID of the selected frame.
pub fn frameId(self: *const Session) ?i64 {
    return if (self.selected < self.frames.len) self.frames[self.selected].id else null;
}

/// The entry of `text`, which the mouse rests on, in the selected frame:
/// evaluated where the adapter evaluates for hovers without side effects,
/// else the local of that name; null for none.
pub fn hover(self: *Session, text: []const u8) Allocator.Error!?Values.Id {
    const v = &self.values;
    if (!self.framesReady() or text.len == 0) return null;
    if (v.hover(text)) |id| return id;
    if (self.caps.evaluate_for_hovers) {
        const id = try v.addHover(text, null);
        try self.ask(.{ .evaluate = v.ref(id) }, try self.adapter.client.evaluate(self.gpa, text, self.frameId(), .hover));
        return id;
    }
    return try v.addHover(text, self.local(text) orelse return null);
}

/// The entry of `text` evaluated in the selected frame as a watch is: that
/// of the watch or hover of it where there is one; null for none.
pub fn evaluate(self: *Session, text: []const u8) Allocator.Error!?Values.Id {
    const v = &self.values;
    if (!self.framesReady() or text.len == 0) return null;
    if (v.watch(text) orelse v.hover(text)) |id| return id;
    const id = try v.addHover(text, null);
    try self.ask(.{ .evaluate = v.ref(id) }, try self.adapter.client.evaluate(self.gpa, text, self.frameId(), .watch));
    return id;
}

/// Moves the stopped thread to line `line` of `file`, running nothing.
pub fn setNext(self: *Session, file: []const u8, line: u32) Allocator.Error!void {
    if (self.state != .stopped or !self.caps.goto_targets) return;
    try self.ask(.{ .goto_targets = line }, try self.adapter.client.gotoTargets(self.gpa, file, line));
}

/// Has the selected frame begun again, whose stop the adapter says; false
/// where there is none.
pub fn restartFrame(self: *Session) Allocator.Error!bool {
    if (!self.framesReady() or !self.caps.restart_frame) return false;
    try self.ask(.restart_frame, try self.adapter.client.restartFrame(self.gpa, self.frameId() orelse return false));
    return true;
}

/// The project's watch expressions, evaluated where they are new.
pub fn setWatches(self: *Session, texts: []const []const u8) Allocator.Error!void {
    var same = texts.len == self.watch_texts.items.len;
    if (same) for (texts, self.watch_texts.items) |a, b| {
        if (!std.mem.eql(u8, a, b)) same = false;
    };
    if (same) return;
    for (self.watch_texts.items) |t| self.gpa.free(t);
    self.watch_texts.clearRetainingCapacity();
    for (texts) |t| {
        const copy = try self.gpa.dupe(u8, t);
        errdefer self.gpa.free(copy);
        try self.watch_texts.append(self.gpa, copy);
    }
    try answers.askWatches(self);
}

/// Whether the stopped thread's frames are all had.
pub fn framesReady(self: *const Session) bool {
    return self.state == .stopped and self.frames_done and self.frames_thread == self.thread;
}

/// The adapter's log: what it wrote to standard error.
pub fn log(self: *const Session) []const u8 {
    return self.adapter.log.items;
}

test {
    _ = @import("_test/session.zig");
}
