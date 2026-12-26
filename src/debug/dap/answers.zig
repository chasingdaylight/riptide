//! What a session does with each message of the adapter's: the start's
//! answers lead to the launch and the configuration, a stop asks for the
//! threads, the stopped thread's call stack, the selected frame's scopes
//! and their variables and the watches there, and the program's output and
//! end are said as the engine's events.

const std = @import("std");
const dap = @import("rstd").dap;
const engine = @import("../engine/__root__.zig");
const image_arch = @import("../info/image_arch.zig");
const Process = @import("../../project/Process.zig");
const Session = @import("Session.zig");
const Values = @import("Values.zig");
const scopes = @import("scopes.zig");

const Allocator = std.mem.Allocator;
const Client = dap.Client;

pub fn handle(s: *Session, arena: Allocator, ev: Client.Event) Allocator.Error!void {
    switch (ev) {
        .none, .reply => {},
        .answered => |r| {
            const p = s.purposeOf(r.seq) orelse return;
            try answered(s, p, r.result);
        },
        .failed => |f| {
            const p = s.purposeOf(f.seq) orelse return;
            try failed(s, arena, p, f.message);
        },
        .event => |e| try event(s, e),
    }
}

fn answered(s: *Session, p: Session.Purpose, result: Client.Result) Allocator.Error!void {
    switch (p) {
        .initialize => {
            if (result == .capabilities) s.caps = result.capabilities;
            s.values.set_variable = s.caps.set_variable;
            s.values.set_expression = s.caps.set_expression;
            s.memory.can_read = s.caps.read_memory;
            s.memory.can_write = s.caps.write_memory;
            try s.ask(.launch, if (s.attached) try s.adapter.client.attach(s.gpa, s.arguments) else try s.adapter.client.launch(s.gpa, s.arguments));
        },
        .launch => {
            s.launched = true;
            try begin(s);
        },
        .configuration_done => {
            s.configuration_done = true;
            try begin(s);
        },
        .set_breakpoints => |numbers| if (result == .breakpoints) try s.bps.answered(numbers, result.breakpoints),
        .run, .pause, .goto, .restart_frame, .end => {},
        // what else it changed is not said, so all of the frame is asked again
        .set => {
            s.memory.invalidate();
            if (s.state == .stopped and s.frames_done) try askFrame(s);
        },
        .read_memory => |r| if (result == .memory) try s.memory.answered(r, result.memory.data),
        // the values may be of what was written
        .write_memory => {
            s.memory.invalidate();
            if (s.state == .stopped and s.frames_done) try askFrame(s);
        },
        .goto_targets => |line| if (result == .goto_targets) try gotTargets(s, line, result.goto_targets),
        .step_in_targets => |stop| if (result == .step_in_targets and s.state == .stopped and s.stops == stop) try gotStepTargets(s, result.step_in_targets),
        .threads => if (result == .threads) try gotThreads(s, result.threads),
        .stack => |thread| if (result == .stack) try gotStack(s, thread, result.stack.frames),
        .scopes => |r| if (result == .scopes and r.gen == s.values.gen) try scopes.got(s, result.scopes),
        .children => |r| if (result == .variables) try scopes.gotChildren(s, r, result.variables),
        .evaluate => |r| if (result == .evaluated) try scopes.gotWatch(s, r, result.evaluated),
    }
}

fn failed(s: *Session, arena: Allocator, p: Session.Purpose, message: []const u8) Allocator.Error!void {
    switch (p) {
        // a launch that fails says why, as the engine's does
        .initialize, .launch => {
            try s.say(.{ .kind = .@"error", .msg_id = 1, .string = try arena.print("There was an error {s} {s}: {s}", .{ if (s.dump) "opening" else if (s.attached) "attaching to" else "starting", std.Io.Dir.path.basename(s.program), message }) });
            try s.say(.{ .kind = .stopped, .cause = .@"error" });
            try s.disconnect();
        },
        .configuration_done => {
            s.configuration_done = true;
            try begin(s);
        },
        // a run that did not start leaves it stopped
        .run => {
            try s.say(.{ .kind = .@"error", .string = message });
            if (s.state == .running) {
                s.state = .stopped;
                try s.say(stoppedEvent(s));
            }
        },
        .pause => {
            // it stopped by itself meanwhile
            if (s.state != .running) return;
            s.pausing = false;
            try s.say(.{ .kind = .@"error", .string = message });
        },
        .set_breakpoints, .set, .goto_targets, .goto, .restart_frame, .step_in_targets => try s.say(.{ .kind = .@"error", .string = message }),
        .read_memory => |r| try s.memory.answered(r, &.{}),
        .write_memory => try s.say(.{ .kind = .@"error", .string = message }),
        .end => {},
        .threads => try gotThreads(s, &.{}),
        .stack => |thread| try gotStack(s, thread, &.{}),
        .scopes => |r| if (r.gen == s.values.gen) try scopes.got(s, &.{}),
        .children => |r| try scopes.gotChildren(s, r, &.{}),
        .evaluate => |r| try scopes.failedWatch(s, r, message),
    }
}

fn event(s: *Session, e: dap.events.Event) Allocator.Error!void {
    switch (e) {
        .initialized => try configure(s),
        .stopped => |st| try stopped(s, st),
        .continued => if (s.state == .stopped) {
            s.state = .running;
            try s.say(.{ .kind = .started });
        },
        .thread, .breakpoint => {},
        .process => |p| {
            if (p.id) |id| s.process_id = std.math.cast(u32, id) orelse 0;
            if (p.pointer_size) |bits| {
                if (bits != s.arch.bitSize()) s.arch = if (bits == 32) .x86 else .x64;
            } else if (try image_arch.ofFile(s.gpa, s.io, p.name)) |x| {
                s.arch = x;
            }
        },
        .module => |m| try module(s, m.reason, m.module),
        .output => |o| switch (o.category) {
            .telemetry => {},
            else => try s.say(.{ .kind = .output, .string = o.output }),
        },
        .exited => |code| s.exit_code = code,
        .terminated => {
            try programEnded(s);
            // the adapter ends once disconnected
            try s.disconnect();
        },
    }
}

/// The breakpoints, then `configurationDone`, once the adapter can take them.
fn configure(s: *Session) Allocator.Error!void {
    if (s.configured) return;
    s.configured = true;
    try s.bps.resend(s);
    if (s.caps.configuration_done) {
        try s.ask(.configuration_done, try s.adapter.client.configurationDone(s.gpa));
    } else s.configuration_done = true;
    try begin(s);
}

/// The stopped thread goes on from the first of the places that is on
/// `line`, else from the first; its `stopped` event says where it is.
fn gotTargets(s: *Session, line: u64, targets: []const dap.types.GotoTarget) Allocator.Error!void {
    if (s.state != .stopped) return;
    const thread = s.thread orelse return;
    if (targets.len == 0) return s.say(.{ .kind = .@"error", .string = "No code for that line in the stopped program." });
    const to = for (targets) |t| {
        if (t.line == line) break t;
    } else targets[0];
    try s.ask(.goto, try s.adapter.client.goto(s.gpa, thread, to.id));
}

fn gotStepTargets(s: *Session, list: []const dap.types.StepInTarget) Allocator.Error!void {
    const a = s.stop_arena.allocator();
    const own = try a.dupe(dap.types.StepInTarget, list);
    for (own) |*t| t.label = try a.dupe(u8, t.label);
    s.step_targets = own;
    s.step_targets_new = true;
}

/// The debuggee is there once launched and configured: said once, and
/// running unless it stopped meanwhile.
fn begin(s: *Session) Allocator.Error!void {
    if (s.begun or !s.launched or !s.configuration_done) return;
    try sayBegun(s);
    if (s.state == .starting) {
        s.state = .running;
        try s.say(.{ .kind = .started });
    }
}

fn sayBegun(s: *Session) Allocator.Error!void {
    if (s.begun) return;
    s.begun = true;
    try s.say(.{ .kind = .new_proc, .entity = s.processHandle() });
}

/// The engine's stop event of the session's stop.
pub fn stoppedEvent(s: *const Session) engine.Event {
    const st = s.stop orelse return .{ .kind = .stopped };
    var ev: engine.Event = .{ .kind = .stopped, .entity = if (s.thread) |t| s.threadHandle(t) else .zero, .parent = s.processHandle() };
    ev.cause = switch (st.reason) {
        .breakpoint, .@"function breakpoint", .@"data breakpoint", .@"instruction breakpoint" => .user_breakpoint,
        .entry => .entry_point,
        .pause => .interrupted_by_halt,
        .exception => .interrupted_by_exception,
        .step => .finished,
        .goto, .other => .null,
    };
    if (ev.cause == .user_breakpoint) {
        for (st.hit_breakpoints) |id| if (s.bps.numberOf(id)) |n| {
            ev.u64_code = n;
            break;
        };
    }
    // the adapter's words for what the engine would say by its code
    if (ev.cause == .interrupted_by_exception) ev.string = st.text orelse st.description orelse st.reason_text;
    return ev;
}

/// Why it stopped, in the protocol's words, which an adapter may not use:
/// to lldb-dap on Windows the stop asked for is the exception of the thread
/// Windows breaks in with, to gdb "stopped"; an exception is "signal" to gdb.
/// The stop at the entry is an exception of the same code to lldb-dap.
fn reasonOf(s: *const Session, st: dap.events.Stopped) dap.events.StopReason {
    if (s.pausing) switch (st.reason) {
        .other => return .pause,
        .exception => if (isBreakIn(st)) return .pause,
        else => {},
    };
    if (s.entry_waits and st.reason == .exception and isBreakIn(st)) return .entry;
    return if (st.reason == .other and std.mem.eql(u8, st.reason_text, "signal")) .exception else st.reason;
}

/// `EXCEPTION_BREAKPOINT`, as lldb-dap writes it.
fn isBreakIn(st: dap.events.Stopped) bool {
    return std.mem.find(u8, st.description orelse "", "0x80000003") != null;
}

fn stopped(s: *Session, st: dap.events.Stopped) Allocator.Error!void {
    if (s.state == .ending or s.state == .ended) return;
    const reason = reasonOf(s, st);
    // the thread Windows broke in with is of no interest
    const thread = if (reason == .pause and st.reason == .exception) s.runThread() orelse st.thread else st.thread;
    try sayBegun(s);
    s.state = .stopped;
    s.pausing = false;
    s.pause_waits = false;
    s.entry_waits = false;
    _ = s.stop_arena.reset(.retain_capacity);
    const a = s.stop_arena.allocator();
    var copy = st;
    copy.reason = reason;
    copy.thread = thread;
    copy.reason_text = try a.dupe(u8, st.reason_text);
    copy.description = if (st.description) |d| try a.dupe(u8, d) else null;
    copy.text = if (st.text) |t| try a.dupe(u8, t) else null;
    copy.hit_breakpoints = try a.dupe(i64, st.hit_breakpoints);
    s.stop = copy;
    s.threads = &.{};
    s.frames = &.{};
    s.step_targets = &.{};
    s.step_targets_new = false;
    s.frames_thread = null;
    s.frames_done = false;
    s.selected = 0;
    s.values.reset();
    s.memory.invalidate();
    s.stops += 1;
    s.thread = thread;
    try s.ask(.threads, try s.adapter.client.threads(s.gpa));
    if (thread) |t| {
        try s.say(stoppedEvent(s));
        try askStack(s, t);
    } else s.stop_waits = true;
}

fn gotThreads(s: *Session, list: []const dap.types.Thread) Allocator.Error!void {
    const a = s.stop_arena.allocator();
    const copy = try a.alloc(dap.types.Thread, list.len);
    for (copy, list) |*d, t| d.* = .{ .id = t.id, .name = try a.dupe(u8, t.name) };
    s.threads = copy;
    if (s.stop_waits and s.state == .stopped) {
        s.stop_waits = false;
        if (copy.len != 0) {
            s.thread = copy[0].id;
            try askStack(s, copy[0].id);
        }
        try s.say(stoppedEvent(s));
    }
    if (s.pause_waits and s.state == .running) {
        s.pause_waits = false;
        if (copy.len != 0) try s.ask(.pause, try s.adapter.client.pause(s.gpa, copy[0].id)) else s.pausing = false;
    }
}

/// Asks for the call stack of `thread`.
pub fn askStack(s: *Session, thread: i64) Allocator.Error!void {
    s.frames = &.{};
    s.frames_thread = thread;
    s.frames_done = false;
    s.selected = 0;
    s.values.reset();
    try s.ask(.{ .stack = thread }, try s.adapter.client.stackTrace(s.gpa, thread, 0, max_frames));
}

/// The most frames asked for.
const max_frames = 256;

fn gotStack(s: *Session, thread: i64, frames: []const dap.types.StackFrame) Allocator.Error!void {
    if (s.frames_thread != thread or s.state != .stopped) return;
    const a = s.stop_arena.allocator();
    const copy = try a.alloc(dap.types.StackFrame, frames.len);
    for (copy, frames) |*d, f| {
        d.* = f;
        d.name = try a.dupe(u8, f.name);
        // one the adapter has the text of is no file, whatever its path
        d.source = if (f.source) |src| if (src.reference != 0) null else .{ .name = try a.dupe(u8, src.name), .path = try a.dupe(u8, src.path) } else null;
        d.instruction_pointer = if (f.instruction_pointer) |ip| try a.dupe(u8, ip) else null;
        d.module = if (f.module) |m| switch (m) {
            .number => m,
            .string => |t| .{ .string = try a.dupe(u8, t) },
        } else null;
    }
    s.frames = copy;
    s.frames_done = true;
    try askFrame(s);
}

/// The selected frame's scopes, and the watches there.
pub fn askFrame(s: *Session) Allocator.Error!void {
    s.values.reset();
    if (s.selected < s.frames.len) {
        try s.ask(.{ .scopes = s.values.ref(0) }, try s.adapter.client.scopes(s.gpa, s.frames[s.selected].id));
    } else s.values.locals = &.{};
    try askWatches(s);
}

/// Each watch evaluated in the selected frame, where it is not yet.
pub fn askWatches(s: *Session) Allocator.Error!void {
    if (s.state != .stopped or !s.frames_done) return;
    for (s.watch_texts.items) |text| {
        if (text.len == 0 or s.values.watch(text) != null) continue;
        const id = try s.values.addWatch(text);
        try s.ask(.{ .evaluate = s.values.ref(id) }, try s.adapter.client.evaluate(s.gpa, text, s.frameId(), .watch));
    }
}

fn module(s: *Session, reason: dap.events.ModuleReason, m: dap.types.Module) Allocator.Error!void {
    for (s.modules.items, 0..) |old, i| if (old.id.eql(m.id)) {
        if (reason == .removed) {
            _ = s.modules.orderedRemove(i);
            return;
        }
        s.modules.items[i] = try copyModule(s, m);
        return;
    };
    if (reason != .removed) try s.modules.append(s.gpa, try copyModule(s, m));
}

fn copyModule(s: *Session, m: dap.types.Module) Allocator.Error!dap.types.Module {
    const a = s.module_arena.allocator();
    return .{
        .id = switch (m.id) {
            .number => m.id,
            .string => |t| .{ .string = try a.dupe(u8, t) },
        },
        .name = try a.dupe(u8, m.name),
        .path = if (m.path) |p| try a.dupe(u8, p) else null,
        .symbol_status = if (m.symbol_status) |p| try a.dupe(u8, p) else null,
        .symbol_file = if (m.symbol_file) |p| try a.dupe(u8, p) else null,
        .address_range = if (m.address_range) |p| try a.dupe(u8, p) else null,
    };
}

/// The debuggee ended: said once, as the engine says a process's end and
/// the run's.
fn programEnded(s: *Session) Allocator.Error!void {
    if (s.finished) return;
    s.finished = true;
    if (s.begun) try s.say(.{ .kind = .end_proc, .entity = s.processHandle(), .u64_code = @bitCast(s.exit_code) });
    try s.say(.{ .kind = .stopped, .cause = .finished });
    s.thread = null;
    s.frames = &.{};
    s.values.reset();
}

/// The last byte of `STATUS_DLL_NOT_FOUND`, 0xc0000135: std gives no more of
/// an exit code.
const dll_not_found = 0x35;

/// The adapter's process ended: the session with it; before the program
/// did, it says so.
pub fn adapterEnded(s: *Session, end: Process.End) Allocator.Error!void {
    const early = !s.finished and s.state != .ending;
    const silent = !s.adapter.heard;
    try programEnded(s);
    s.state = .ended;
    if (!early) return;
    var buf: [96]u8 = undefined;
    const how: []const u8 = switch (end) {
        .exited => |code| std.mem.print(&buf, "exited with code {d}", .{code}) catch "exited",
        .killed, .stopped => "was ended",
        .failed => |why| std.mem.print(&buf, "could not be started ({s})", .{why}) catch "could not be started",
    };
    const words = s.adapter.lastWords(300);
    var text_buf: [480]u8 = undefined;
    const text = (if (words.len != 0)
        std.mem.print(&text_buf, "The debug adapter {s} before the program ended: {s}", .{ how, words })
    else if (silent and end == .exited and end.exited == dll_not_found)
        std.mem.print(&text_buf, "The debug adapter {s} as it started, as Windows ends a program without a DLL it needs; lldb-dap needs a python3.dll on the PATH", .{how})
    else
        std.mem.print(&text_buf, "The debug adapter {s} before the program ended", .{how})) catch "The debug adapter ended before the program did";
    // after the end, so that the status bar says it last
    try s.say(.{ .kind = .@"error", .msg_id = if (s.begun) 0 else 1, .string = text });
}
