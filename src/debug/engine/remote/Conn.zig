//! One connection to a gdb remote server and the target behind it: its one
//! process, the threads (a guest's processors), the image it runs, and the
//! traps put there. RIPTIDE's own (#820); the protocol is `rstd.gdbremote`.
//! The control thread's but for `readRegs`, `writeRegs`, `read` and
//! `write`, which `Remote.zig` lets others call while it stands still.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("../types.zig");
const TrapSet = @import("traps.zig").Set;
const address_text = @import("address.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const net = Io.net;
const demon = rstd.demon;
const gdb = rstd.gdbremote;
const Handle = types.Handle;
const RegBlock = rstd.arch.x64.RegBlock;
const Conn = @This();

pub const Params = struct {
    /// `HOST:PORT`.
    address: []const u8,
    /// The ELF image the target runs, on this machine.
    image: []const u8,
    /// How far from its own addresses the image was loaded.
    load_offset: u64 = 0,
};

/// A thread; `regs` as last read since it stopped.
const Thread = struct { id: gdb.stop.ThreadId, gone: bool = false, regs: ?RegBlock = null };

/// The process ID it is given: no Windows process has it.
pub const pid = 1;
/// The numbers of a connection's handles.
const process_number = 0;
const module_number = 1;
const first_thread = 2;

/// What is said with the next run, before the target runs.
const Next = enum { arrive, run, ended };

gpa: Allocator,
io: Io,
/// The number of the connection, in its handles.
gen: u32,
stream: net.Stream = undefined,
in_buf: [4096]u8 = undefined,
out_buf: [4096]u8 = undefined,
in: net.Stream.Reader = undefined,
out: net.Stream.Writer = undefined,
client: *gdb.Client = undefined,

image: []const u8 = "",
range: demon.Range = .{},
entry_voff: u64 = 0,
threads: std.ArrayList(Thread) = .empty,
/// Guards the registers kept.
regs_mutex: Io.Mutex = .init,
traps: TrapSet = .{},
next: Next = .arrive,
/// The thread that steps, while it does.
stepping: ?Handle = null,
/// The thread it stopped in, whose view of the memory is read: a guest's
/// processors have page tables of their own.
at: ?gdb.stop.ThreadId = null,
/// The signal the target is stopped with, for it to be given.
signal: u8 = 0,
/// Why and how it ended.
end_text: []const u8 = "",
exit_code: u32 = 0,

pub fn processHandle(c: *const Conn) Handle {
    return types.remoteHandle(process_number, c.gen);
}

pub fn moduleHandle(c: *const Conn) Handle {
    return types.remoteHandle(module_number, c.gen);
}

fn threadHandle(c: *const Conn, i: usize) Handle {
    return types.remoteHandle(@intCast(first_thread + i), c.gen);
}

fn threadOf(c: *Conn, h: Handle) ?*Thread {
    const n = types.remoteNumber(h);
    if (h.gen != c.gen or n < first_thread or n - first_thread >= c.threads.items.len) return null;
    const t = &c.threads.items[n - first_thread];
    return if (t.gone) null else t;
}

/// Connects, or says in `why`, in `arena`, what kept it from that.
pub fn open(gpa: Allocator, io: Io, arena: Allocator, gen: u32, p: Params, why: *[]const u8) Allocator.Error!?*Conn {
    const c = try gpa.create(Conn);
    c.* = .{ .gpa = gpa, .io = io, .gen = gen };
    var stage: enum { nothing, stream, client } = .nothing;
    c.connect(arena, p, why, &stage) catch |err| {
        switch (stage) {
            .nothing => c.free(),
            .stream => {
                c.stream.close(io);
                c.free();
            },
            .client => c.close(),
        }
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return null;
    };
    return c;
}

fn connect(c: *Conn, arena: Allocator, p: Params, why: *[]const u8, stage: anytype) error{ OutOfMemory, Failed }!void {
    try c.readImage(arena, p, why);
    const address = address_text.parse(p.address) orelse {
        why.* = try arena.print("\"{s}\" is no address, as 127.0.0.1:1234 is", .{p.address});
        return error.Failed;
    };
    // the protocol has no password and no encryption
    if (!address_text.isLoopback(address)) {
        why.* = "it is not on this machine, and a gdb server is reached there only through a tunnel, such as SSH's";
        return error.Failed;
    }
    c.stream = address.connect(c.io, .{ .mode = .stream }) catch |err| {
        why.* = if (err == error.ConnectionRefused) try arena.print("nothing listens at {s}", .{p.address}) else try arena.print("{s} could not be reached ({t})", .{ p.address, err });
        return error.Failed;
    };
    stage.* = .stream;
    c.in = c.stream.reader(c.io, &c.in_buf);
    c.out = c.stream.writer(c.io, &c.out_buf);
    c.client = gdb.Client.init(c.gpa, c.io, &c.in.interface, &c.out.interface, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            why.* = "no thread could be made to read from it";
            return error.Failed;
        },
    };
    stage.* = .client;
    const first = c.client.connect(arena) catch |err| {
        why.* = switch (@as(anyerror, err)) {
            error.OutOfMemory => return error.OutOfMemory,
            error.ConnectionLost => try arena.print("{s} does not answer as a gdb server does", .{p.address}),
            error.Unsupported => "its gdb server lacks what RIPTIDE needs (vCont)",
            else => |e| try arena.print("its gdb server's answer could not be read ({t})", .{e}),
        };
        return error.Failed;
    };
    if (first != .stopped) {
        why.* = "it has already ended";
        return error.Failed;
    }
    if (!gdb.x64.describes(c.client.description)) {
        const arch = c.client.description.architecture;
        why.* = if (arch.len != 0) try arena.print("its processor is {s}, and RIPTIDE debugs x86-64", .{arch}) else "its gdb server does not describe an x86-64 processor";
        return error.Failed;
    }
    const ids = c.client.threads(arena) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        why.* = "its gdb server does not name its threads";
        return error.Failed;
    };
    for (ids) |id| try c.threads.append(c.gpa, .{ .id = id });
    c.at = first.stopped.thread orelse if (ids.len != 0) ids[0] else null;
}

/// The image's place, entry point and processor.
fn readImage(c: *Conn, arena: Allocator, p: Params, why: *[]const u8) error{ OutOfMemory, Failed }!void {
    const name = Io.Dir.path.basename(p.image);
    const data = Io.Dir.cwd().readFileAlloc(c.io, p.image, c.gpa, .unlimited) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        why.* = try arena.print("{s} could not be read ({t})", .{ p.image, err });
        return error.Failed;
    };
    defer c.gpa.free(data);
    const file = rstd.elf.File.init(data) catch {
        why.* = try arena.print("{s} is no ELF image of 64 bits, which a gdb target runs", .{name});
        return error.Failed;
    };
    const range = file.range() orelse rstd.unwind.Range{ .min = 0, .max = 0 };
    if (file.header.machine != .X86_64 or range.max <= range.min) {
        why.* = try arena.print("{s} has no x86-64 code", .{name});
        return error.Failed;
    }
    c.image = try c.gpa.dupe(u8, p.image);
    c.range = .{ .min = range.min +% p.load_offset, .max = range.max +% p.load_offset };
    c.entry_voff = file.header.entry -% range.min;
}

/// Ends the connection; what it is connected to is told nothing.
pub fn close(c: *Conn) void {
    c.stream.shutdown(c.io, .both) catch {};
    c.client.deinit();
    c.stream.close(c.io);
    c.free();
}

fn free(c: *Conn) void {
    c.gpa.free(c.image);
    c.threads.deinit(c.gpa);
    c.traps.deinit(c.gpa);
    c.gpa.destroy(c);
}

/// Whether it stands still, as far as is known.
pub fn isStopped(c: *Conn) bool {
    return !c.client.running.load(.acquire);
}

pub fn kill(c: *Conn) void {
    c.client.kill() catch {};
    c.finish("Ended the target", 0);
}

pub fn detach(c: *Conn) void {
    c.traps.takeOut(c.client);
    c.client.detach(null) catch {};
    c.finish("", 0);
}

/// It is over: the next run says so.
fn finish(c: *Conn, text: []const u8, code: u32) void {
    c.next = .ended;
    c.end_text = text;
    c.exit_code = code;
}

/// Whether nothing is left to be said of it, so that it may be closed.
pub fn isOver(c: *const Conn) bool {
    return c.next == .ended and c.threads.items.len == 0;
}

/// Runs as `ctrls` say until something is to be said; the events, in
/// `arena`. `halt` asks it to stop, from any thread, and stays set until the
/// control thread takes it back.
pub fn run(c: *Conn, arena: Allocator, ctrls: demon.RunCtrls, halt: *const std.atomic.Value(bool)) Allocator.Error![]demon.Event {
    var out: std.ArrayList(demon.Event) = .empty;
    switch (c.next) {
        .arrive => {
            try c.arrival(arena, &out);
            c.next = .run;
        },
        .ended => try c.departure(arena, &out),
        .run => c.goOn(arena, ctrls, halt, &out) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            c.finish(if (err == error.ConnectionLost) "The connection was lost" else try arena.print("The connection was ended: the gdb server answered with something else ({t})", .{err}), 0);
            try c.departure(arena, &out);
        },
    }
    return out.items;
}

/// The process as it is found, as a launch's first events say it.
fn arrival(c: *Conn, arena: Allocator, out: *std.ArrayList(demon.Event)) Allocator.Error!void {
    try out.append(arena, .{ .kind = .create_process, .process = c.processHandle(), .arch = .x64, .code = pid });
    for (0..c.threads.items.len) |i| try c.newThread(arena, i, out);
    const info = try arena.create(demon.ModuleInfo);
    info.* = .{
        .arch = .x64,
        .vsize = c.range.len(),
        .entry_point_voff = c.entry_voff,
        .module_path = c.image,
        .debug_info_path = c.image,
    };
    try out.append(arena, .{
        .kind = .load_module,
        .process = c.processHandle(),
        .module = c.moduleHandle(),
        .arch = .x64,
        .address = c.range.min,
        .size = c.range.len(),
        .string = c.image,
        .module_info = info,
    });
    try out.append(arena, .{ .kind = .handshake_complete, .process = c.processHandle(), .thread = c.threadHandle(0), .arch = .x64 });
}

fn newThread(c: *Conn, arena: Allocator, i: usize, out: *std.ArrayList(demon.Event)) Allocator.Error!void {
    const id = c.threads.items[i].id;
    // the stub's words for it, such as QEMU's "CPU#0 [running]"
    const name = c.client.threadInfo(arena, id) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory else "";
    try out.append(arena, .{ .kind = .create_thread, .process = c.processHandle(), .thread = c.threadHandle(i), .arch = .x64, .code = @truncate(id.tid), .string = name });
}

fn departure(c: *Conn, arena: Allocator, out: *std.ArrayList(demon.Event)) Allocator.Error!void {
    for (c.threads.items, 0..) |t, i| {
        if (!t.gone) try out.append(arena, .{ .kind = .exit_thread, .process = c.processHandle(), .thread = c.threadHandle(i), .arch = .x64 });
    }
    try out.append(arena, .{ .kind = .unload_module, .process = c.processHandle(), .module = c.moduleHandle(), .arch = .x64, .string = try arena.dupe(u8, c.image) });
    try out.append(arena, .{ .kind = .exit_process, .process = c.processHandle(), .arch = .x64, .code = c.exit_code, .string = c.end_text });
    c.threads.clearRetainingCapacity();
}

/// How long one wait for the target is, between looks at whether it is to
/// be halted.
const turn_ms = 20;
const halt_ms = 10_000;

const RunError = gdb.Client.Error;

fn goOn(c: *Conn, arena: Allocator, ctrls: demon.RunCtrls, halt: *const std.atomic.Value(bool), out: *std.ArrayList(demon.Event)) RunError!void {
    // after an output event it still runs
    if (c.isStopped()) {
        const step = !ctrls.single_step_thread.isZero();
        if (!step and halt.load(.acquire)) {
            const first = c.anyThread();
            return out.append(arena, .{ .kind = .halt, .process = c.processHandle(), .thread = first, .arch = .x64, .instruction_pointer = try c.rip(first) });
        }
        if (step) {
            const h = ctrls.single_step_thread;
            const at = try c.rip(h);
            // one at the instruction itself would stop it where it is
            c.traps.stepOff(c.client, at);
        } else if (try c.traps.place(c.gpa, arena, c.client, ctrls.traps)) |text| {
            try out.append(arena, .{ .kind = .debug_string, .process = c.processHandle(), .thread = c.anyThread(), .arch = .x64, .string = text });
        }
        const actions = try c.actionsOf(arena, ctrls);
        if (actions.len == 0) return out.append(arena, .{ .kind = .@"error", .error_kind = .invalid_handle });
        c.forgetRegs();
        c.stepping = if (step) ctrls.single_step_thread else null;
        c.signal = 0;
        try c.client.resumeWith(actions);
    }
    var asked = false;
    // the turns since: one that does not stop when told to is lost
    var turns: u32 = 0;
    while (true) {
        const reply = try c.client.waitStop(arena, turn_ms) orelse {
            if (!asked and halt.load(.acquire)) {
                try c.client.interrupt();
                asked = true;
            }
            turns += @intFromBool(asked);
            if (turns * turn_ms > halt_ms) return error.ConnectionLost;
            continue;
        };
        return c.say(arena, reply, out);
    }
}

fn anyThread(c: *Conn) Handle {
    for (c.threads.items, 0..) |t, i| if (!t.gone) return c.threadHandle(i);
    return .zero;
}

/// What each thread does; nothing for one that is to stand still.
fn actionsOf(c: *Conn, arena: Allocator, ctrls: demon.RunCtrls) Allocator.Error![]const gdb.Client.Action {
    var list: std.ArrayList(gdb.Client.Action) = .empty;
    if (!ctrls.single_step_thread.isZero()) {
        if (c.threadOf(ctrls.single_step_thread)) |t| try list.append(arena, .{ .do = .step, .thread = t.id });
        return list.items;
    }
    const go: gdb.Client.Action.Do = if (!ctrls.ignore_previous_exception and c.signal != 0) .{ .go_with = c.signal } else .go;
    var all = true;
    for (c.threads.items, 0..) |t, i| {
        if (t.gone) continue;
        const h = if (ctrls.run_entities_are_processes) c.processHandle() else c.threadHandle(i);
        const named = for (ctrls.run_entities) |e| {
            if (e.eql(h)) break true;
        } else false;
        if (named == ctrls.run_entities_are_unfrozen) try list.append(arena, .{ .do = go, .thread = t.id }) else all = false;
    }
    if (all and list.items.len != 0) return arena.dupe(gdb.Client.Action, &.{.{ .do = go }});
    return list.items;
}

/// The events of a stop.
fn say(c: *Conn, arena: Allocator, reply: gdb.stop.Reply, out: *std.ArrayList(demon.Event)) RunError!void {
    switch (reply) {
        .output => |hex| {
            const text = try arena.alloc(u8, hex.len / 2);
            return out.append(arena, .{ .kind = .debug_string, .process = c.processHandle(), .thread = c.anyThread(), .arch = .x64, .string = gdb.packet.unhex(text, hex) orelse "" });
        },
        .exited => |e| c.finish("", @truncate(e.code)),
        .killed => |k| c.finish(try arena.print("The target was ended by {s}", .{try signalText(arena, @backingInt(k.signal))}), 0),
        .nothing_left => c.finish("", 0),
        .stopped => |s| return c.stopped(arena, s.signal, s.thread, s.reason, out),
    }
    return c.departure(arena, out);
}

fn stopped(c: *Conn, arena: Allocator, signal: gdb.stop.Signal, id: ?gdb.stop.ThreadId, reason: gdb.stop.Reason, out: *std.ArrayList(demon.Event)) RunError!void {
    const stepped = c.stepping;
    c.stepping = null;
    // threads come and go where the target is no guest
    if (stepped == null) try c.lookAtThreads(arena, out);
    const thread = c.handleOf(id) orelse stepped orelse c.anyThread();
    const at = try c.rip(thread);
    if (c.threadOf(thread)) |t| c.at = t.id;
    var ev: demon.Event = .{ .kind = .trap, .process = c.processHandle(), .thread = thread, .arch = .x64, .instruction_pointer = at, .flags = 0 };
    switch (signal) {
        .int => ev.kind = .halt,
        .trap => if (stepped != null) {
            ev.kind = .single_step;
        } else if (reason == .watch) {
            ev.kind = .breakpoint;
            ev.address = reason.watch.addr;
            if (c.traps.watching(reason.watch.addr)) |t| {
                ev.address = t.vaddr;
                ev.user_data = t.id;
            }
        } else if (c.traps.inCode(at)) |t| {
            ev.kind = .breakpoint;
            // one on what runs is a data breakpoint's too
            if (t.flags != 0) {
                ev.address = t.vaddr;
                ev.user_data = t.id;
            }
        },
        _ => {
            c.signal = @backingInt(signal);
            ev.kind = .exception;
            // stops whatever the filters are, which are Windows's codes
            ev.exception_repeated = true;
            ev.string = try signalText(arena, c.signal);
        },
    }
    try out.append(arena, ev);
}

/// The numbers are gdb's own, which are Unix's for these.
fn signalText(arena: Allocator, n: u8) Allocator.Error![]const u8 {
    const name = switch (n) {
        3 => "SIGQUIT",
        4 => "SIGILL",
        6 => "SIGABRT",
        8 => "SIGFPE",
        10 => "SIGBUS",
        11 => "SIGSEGV",
        else => return arena.print("signal {d}", .{n}),
    };
    return arena.print("signal {d} ({s})", .{ n, name });
}

fn handleOf(c: *Conn, id: ?gdb.stop.ThreadId) ?Handle {
    const want = id orelse return null;
    for (c.threads.items, 0..) |t, i| if (!t.gone and t.id.tid == want.tid) return c.threadHandle(i);
    return null;
}

/// The threads begun and ended since the last stop.
fn lookAtThreads(c: *Conn, arena: Allocator, out: *std.ArrayList(demon.Event)) RunError!void {
    const ids = try c.client.threads(arena);
    for (c.threads.items, 0..) |*t, i| {
        if (t.gone) continue;
        const there = for (ids) |id| {
            if (id.tid == t.id.tid) break true;
        } else false;
        if (there) continue;
        t.gone = true;
        try out.append(arena, .{ .kind = .exit_thread, .process = c.processHandle(), .thread = c.threadHandle(i), .arch = .x64 });
    }
    for (ids) |id| {
        if (c.handleOf(id) != null) continue;
        {
            c.regs_mutex.lockUncancelable(c.io);
            defer c.regs_mutex.unlock(c.io);
            try c.threads.append(c.gpa, .{ .id = id });
        }
        try c.newThread(arena, c.threads.items.len - 1, out);
    }
}

fn forgetRegs(c: *Conn) void {
    c.regs_mutex.lockUncancelable(c.io);
    defer c.regs_mutex.unlock(c.io);
    for (c.threads.items) |*t| t.regs = null;
}

fn rip(c: *Conn, thread: Handle) RunError!u64 {
    var block: RegBlock = .{};
    try c.fetchRegs(thread, &block);
    return block.rip;
}

fn fetchRegs(c: *Conn, thread: Handle, dst: *RegBlock) RunError!void {
    c.regs_mutex.lockUncancelable(c.io);
    defer c.regs_mutex.unlock(c.io);
    const t = c.threadOf(thread) orelse return error.Refused;
    if (t.regs == null) {
        var block: RegBlock = .{};
        try c.client.readRegs(t.id, &block);
        t.regs = block;
    }
    if (t.regs) |*r| dst.* = r.*;
}

pub fn readRegs(c: *Conn, thread: Handle, dst: *RegBlock) Allocator.Error!bool {
    if (!c.isStopped()) return false;
    c.fetchRegs(thread, dst) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else false;
    return true;
}

pub fn writeRegs(c: *Conn, thread: Handle, src: *const RegBlock) Allocator.Error!bool {
    c.regs_mutex.lockUncancelable(c.io);
    defer c.regs_mutex.unlock(c.io);
    const t = c.threadOf(thread) orelse return false;
    t.regs = null;
    c.client.writeRegs(t.id, src) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else false;
    return true;
}

/// The bytes from `vaddr` on as the target has them without the traps; the
/// count read.
pub fn read(c: *Conn, vaddr: u64, dst: []u8) u64 {
    const got = c.client.readMemory(c.at, vaddr, dst) catch return 0;
    c.traps.hide(vaddr, dst[0..got]);
    return got;
}

pub fn write(c: *Conn, vaddr: u64, src: []const u8) bool {
    if (src.len == 0) return true;
    // what is written goes under them
    c.traps.takeOutOf(c.client, vaddr, src.len);
    c.client.writeMemory(c.at, vaddr, src) catch return false;
    return true;
}
