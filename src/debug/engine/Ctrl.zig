//! The control thread: it owns the demon, takes the interface's messages,
//! runs the debuggees and sends events back, and keeps the entity store
//! those events describe. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`D_CtrlState`, the user and control
//! queues, `d_ctrl_thread__entry_point`) at d33d0a49 (MIT; Epic Games
//! Tools). The queues hold copies of messages and events in arenas rather
//! than serialized in ring buffers; one entity store serves both threads,
//! under a lock, where the reference keeps one for each.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const entities = @import("entities.zig");
const module_info = @import("module_info.zig");
const info = @import("../info/__root__.zig");
const ops = @import("ops.zig");
const run = @import("run.zig");
const step = @import("step.zig");
const regs = @import("regs.zig");
const memory = @import("memory.zig");
const call_stack = @import("call_stack.zig");
const tls = @import("tls.zig");
const hits = @import("hits.zig");
const output_pipe = @import("output_pipe.zig");
const LaunchJobs = @import("LaunchJobs.zig");
const Dumps = @import("dumps/Store.zig");
const ImageFetcher = @import("dumps/ImageFetcher.zig");
const open_dump = @import("dumps/open.zig");
const write_dump = @import("dumps/write.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Atomic = std.atomic.Value;
const demon = rstd.demon;
const Msg = types.Msg;
const Event = types.Event;
const Handle = types.Handle;
const DebugInfo = info.DebugInfo;
const artifact = rstd.artifact;
const RegBlock = rstd.arch.x64.RegBlock;

const Ctrl = @This();

pub const Makers = struct {
    call_stack: Maker = .{ .create = call_stack.create, .destroy = call_stack.destroy },
    memory: Maker = .{ .create = memory.create, .destroy = memory.destroy },
    tls: Maker = .{ .create = tls.create },

    pub const Maker = struct { create: artifact.CreateFn, destroy: ?artifact.DestroyFn = null };
};

pub const Options = struct {
    /// How long a run waits for a module's debug info before it resolves
    /// breakpoints without it; the reference waits for as long as it takes.
    debug_info_wait_us: u64 = 60 * std.time.us_per_s,
    /// Called after events are pushed, from the control thread; the
    /// window asks for a frame.
    wakeup_hook: ?*const fn (ctx: ?*anyopaque) void = null,
    wakeup_ctx: ?*anyopaque = null,
};

gpa: Allocator,
io: Io,
di: *DebugInfo,
opts: Options,
dmn: demon.Demon,
/// The crash dumps open.
dumps: Dumps,
/// What their modules' images are fetched by.
images: ImageFetcher,
/// The exception the debuggees are stopped at, for a crash dump of them.
exception: ?write_dump.Exception = null,
/// The next demon run gives the program that exception.
give_exception: bool = false,
thread: std.Thread = undefined,
modules: module_info.Cache,
reg_cache: regs.Cache,
/// Memory, call stacks and TLS addresses, computed on its workers.
cache: *artifact.Cache,
/// What makes the cache's artifacts on its threads: the code that made
/// this, as an interface loaded later asks for them too (#783).
makers: Makers = .{},
pages: memory.Store,

/// The messages the control thread has yet to take, in `msg_arena`.
msg_mutex: Io.Mutex = .init,
msg_cv: Io.Condition = .init,
msg_arena: std.heap.ArenaAllocator,
msgs: std.ArrayList(Msg) = .empty,
quit: bool = false,
/// The control thread's: `ops.end` goes on, which no halt interrupts.
ending: bool = false,
/// The processes attached to, gone ones among them; the control thread's.
attached: std.ArrayList(Handle) = .empty,
/// The jobs of the processes launched; the control thread's.
jobs: LaunchJobs = .{},
/// The control thread has taken messages and not yet finished them.
busy: bool = false,

/// The events the interface has yet to take, in `event_arena`.
event_mutex: Io.Mutex = .init,
event_cv: Io.Condition = .init,
event_arena: std.heap.ArenaAllocator,
events: std.ArrayList(Event) = .empty,

/// Written by the control thread only; read by others under a shared lock.
store_lock: Io.RwLock = .init,
store: entities.Store,

run_gen: Atomic(u64) = .init(0),
mem_gen: Atomic(u64) = .init(0),
reg_gen: Atomic(u64) = .init(0),
run_state: Atomic(bool) = .init(false),

/// Called after events are pushed, from the control thread.
wakeup_hook: ?*const fn (ctx: ?*anyopaque) void = null,
wakeup_ctx: ?*anyopaque = null,

// The control thread's own state.
launch_or_attach_counter: u64 = 0,
process_counter: u64 = 0,
/// Demon events taken from a run and not yet handled, from `dmn_head` on.
dmn_arena: std.heap.ArenaAllocator,
dmn_events: std.ArrayList(demon.Event) = .empty,
dmn_head: usize = 0,
user_entry_points_arena: std.heap.ArenaAllocator,
user_entry_points: []const []const u8 = &.{},
/// The breakpoints' hits; a launch or an attach with nothing debugged
/// starts them again.
hit_counts: hits.Counts = .{},
/// The traps the processor cannot watch, by ID, said since the launch.
refused: std.AutoHashMapUnmanaged(u64, void) = .empty,
/// The readers of the launched programs' output (`output_pipe.zig`).
readers: std.ArrayList(output_pipe.Reader) = .empty,

pub const InitError = Allocator.Error || std.Thread.SpawnError;

/// Starts the control thread. `di` must outlive the result.
pub fn init(gpa: Allocator, io: Io, di: *DebugInfo, opts: Options) InitError!*Ctrl {
    const c = try gpa.create(Ctrl);
    errdefer gpa.destroy(c);
    c.* = .{
        .gpa = gpa,
        .io = io,
        .di = di,
        .opts = opts,
        .dmn = try .init(gpa),
        .dumps = .init(gpa, io),
        .images = .{ .ctrl = c },
        .modules = .init(gpa, io),
        .reg_cache = .init(gpa, io),
        .cache = undefined,
        .pages = .init(gpa, io),
        .msg_arena = .init(gpa),
        .event_arena = .init(gpa),
        .store = undefined,
        .dmn_arena = .init(gpa),
        .user_entry_points_arena = .init(gpa),
    };
    c.dumps.fetcher = &c.images;
    c.wakeup_hook = opts.wakeup_hook;
    c.wakeup_ctx = opts.wakeup_ctx;
    errdefer c.freeState();
    c.store = try .init(gpa);
    errdefer c.store.deinit();
    c.cache = try artifact.Cache.init(gpa, io, .{ .workers = 2 });
    errdefer c.cache.deinit();
    c.thread = try std.Thread.spawn(.{}, entryPoint, .{c});
    return c;
}

/// Lets every process attached to go, kills the others still debugged,
/// waits for that, and ends the control thread.
pub fn deinit(c: *Ctrl) void {
    {
        c.msg_mutex.lockUncancelable(c.io);
        defer c.msg_mutex.unlock(c.io);
        c.msgs.append(c.gpa, .{ .kind = .end }) catch {};
        c.quit = true;
        c.msg_cv.broadcast(c.io);
        // a run going on is halted, for the thread to take the message
        while (c.msgs.items.len != 0) {
            c.msg_cv.waitTimeout(c.io, &c.msg_mutex, .{ .duration = .{ .raw = .fromMilliseconds(20), .clock = .awake } }) catch {};
            if (c.busy and c.msgs.items.len != 0) _ = c.dmn.halt(0, 0);
        }
    }
    c.thread.join();
    c.images.stop();
    output_pipe.stopAll(c);
    // the cache's workers read the store, the pages and the demon
    c.cache.deinit();
    c.store.deinit();
    c.freeState();
    c.gpa.destroy(c);
}

fn freeState(c: *Ctrl) void {
    c.dmn.deinit();
    c.dumps.deinit();
    c.images.deinit();
    c.modules.deinit();
    c.reg_cache.deinit();
    c.pages.deinit();
    c.msgs.deinit(c.gpa);
    c.attached.deinit(c.gpa);
    c.jobs.deinit(c.gpa);
    c.hit_counts.map.deinit(c.gpa);
    c.refused.deinit(c.gpa);
    c.msg_arena.deinit();
    c.events.deinit(c.gpa);
    c.event_arena.deinit();
    c.dmn_events.deinit(c.gpa);
    c.dmn_arena.deinit();
    c.user_entry_points_arena.deinit();
}

/// `d_u2c_push_msgs`: queues copies of `msgs` for the control thread.
pub fn pushMsgs(c: *Ctrl, msgs: []const Msg) Allocator.Error!void {
    c.msg_mutex.lockUncancelable(c.io);
    defer c.msg_mutex.unlock(c.io);
    try c.msgs.ensureUnusedCapacity(c.gpa, msgs.len);
    for (msgs) |m| c.msgs.appendAssumeCapacity(try m.clone(c.msg_arena.allocator()));
    c.msg_cv.broadcast(c.io);
}

/// `d_c2u_pop_events`: the events since the last call, copied to `arena`.
pub fn popEvents(c: *Ctrl, arena: Allocator) Allocator.Error![]Event {
    c.event_mutex.lockUncancelable(c.io);
    defer c.event_mutex.unlock(c.io);
    return c.takeEventsLocked(arena);
}

/// `popEvents`, waiting up to `timeout_ns` for one to come.
pub fn waitEvents(c: *Ctrl, arena: Allocator, timeout_ns: u64) Allocator.Error![]Event {
    c.event_mutex.lockUncancelable(c.io);
    defer c.event_mutex.unlock(c.io);
    if (c.events.items.len == 0) {
        c.event_cv.waitTimeout(c.io, &c.event_mutex, .{ .duration = .{ .raw = .fromNanoseconds(@intCast(timeout_ns)), .clock = .awake } }) catch {};
    }
    return c.takeEventsLocked(arena);
}

fn takeEventsLocked(c: *Ctrl, arena: Allocator) Allocator.Error![]Event {
    const out = try arena.alloc(Event, c.events.items.len);
    for (out, c.events.items) |*d, s| {
        d.* = s;
        d.string = try arena.dupe(u8, s.string);
        d.thrown = try s.thrown.dupe(arena);
    }
    c.events.clearRetainingCapacity();
    _ = c.event_arena.reset(.retain_capacity);
    return out;
}

/// The entity store for reading, until `unlockEntities`.
pub fn lockEntities(c: *Ctrl) *const entities.Store {
    c.store_lock.lockSharedUncancelable(c.io);
    return &c.store;
}

pub fn unlockEntities(c: *Ctrl) void {
    c.store_lock.unlockShared(c.io);
}

/// `d_run_gen`, `d_mem_gen`, `d_reg_gen`: bumped as the debuggees run.
pub fn runGen(c: *Ctrl) u64 {
    return c.run_gen.load(.acquire);
}

pub fn memGen(c: *Ctrl) u64 {
    return c.mem_gen.load(.acquire);
}

pub fn regGen(c: *Ctrl) u64 {
    return c.reg_gen.load(.acquire);
}

/// Whether the control thread is handling messages.
pub fn isRunning(c: *Ctrl) bool {
    return c.run_state.load(.acquire);
}

pub fn bumpGens(c: *Ctrl) void {
    _ = c.run_gen.fetchAdd(1, .acq_rel);
    _ = c.mem_gen.fetchAdd(1, .acq_rel);
    _ = c.reg_gen.fetchAdd(1, .acq_rel);
}

/// `d_c2u_push_events`, from the control thread: applies the events to
/// the store, then queues copies for the interface.
pub fn pushEvents(c: *Ctrl, evs: []const Event) Allocator.Error!void {
    if (evs.len == 0) return;
    {
        c.store_lock.lockUncancelable(c.io);
        defer c.store_lock.unlock(c.io);
        for (evs) |e| c.evictRegs(e);
        try c.store.applyEvents(evs);
    }
    {
        c.event_mutex.lockUncancelable(c.io);
        defer c.event_mutex.unlock(c.io);
        try c.events.ensureUnusedCapacity(c.gpa, evs.len);
        for (evs) |e| {
            var copy = e;
            copy.string = try c.event_arena.allocator().dupe(u8, e.string);
            copy.thrown = try e.thrown.dupe(c.event_arena.allocator());
            c.events.appendAssumeCapacity(copy);
        }
        c.event_cv.broadcast(c.io);
    }
    if (c.wakeup_hook) |hook| hook(c.wakeup_ctx);
}

/// Forgets the registers of the threads an event ends.
fn evictRegs(c: *Ctrl, e: Event) void {
    switch (e.kind) {
        .end_thread => c.reg_cache.evict(e.entity),
        .end_proc => {
            const p = c.store.fromHandle(e.entity) orelse return;
            var t = p.first;
            while (t) |x| : (t = x.next) {
                if (x.kind == .thread) c.reg_cache.evict(x.handle);
            }
        },
        else => {},
    }
}

/// `d_cached_reg_block_from_thread`: the thread's registers as last read
/// while it was stopped.
pub fn regBlock(c: *Ctrl, thread: Handle) Allocator.Error!RegBlock {
    if (types.isDump(thread)) {
        var block: RegBlock = .{};
        _ = c.dumps.readRegs(thread, &block);
        return block;
    }
    return c.reg_cache.get(&c.dmn, thread, c.regGen());
}

/// `d_process_read`: the bytes from `vaddr` on, of a debuggee or a crash
/// dump, stopping at the first that does not read; the count read.
pub fn read(c: *Ctrl, process: Handle, vaddr: u64, dst: []u8) u64 {
    return if (types.isDump(process)) c.dumps.read(process, vaddr, dst) else c.dmn.read(process, vaddr, dst);
}

/// The first memory of a process at or past `vaddr` that can be read, or
/// its part from there on; null past the last, and while it runs.
pub fn nextReadable(c: *Ctrl, process: Handle, vaddr: u64) ?rstd.demon.Range {
    return if (types.isDump(process)) c.dumps.nextReadable(process, vaddr) else c.dmn.nextReadable(process, vaddr);
}

/// `d_thread_read_reg_block`: false where they cannot be read now.
pub fn readRegs(c: *Ctrl, thread: Handle, dst: *RegBlock) Allocator.Error!bool {
    return if (types.isDump(thread)) c.dumps.readRegs(thread, dst) else c.dmn.readRegs(thread, dst);
}

/// Where a module's thread-local storage is for a thread; null where that
/// cannot be read now.
pub fn moduleTlsVaddr(c: *Ctrl, thread: Handle, module: Handle) ?u64 {
    return if (types.isDump(thread)) c.dumps.moduleTlsVaddr(thread, module) else c.dmn.moduleTlsVaddr(thread, module);
}

/// Whether the control thread has handled every message pushed so far.
pub fn idle(c: *Ctrl) bool {
    c.msg_mutex.lockUncancelable(c.io);
    defer c.msg_mutex.unlock(c.io);
    return !c.busy and c.msgs.items.len == 0;
}

/// Waits up to `timeout_ns` until the control thread has handled every
/// message pushed so far; false where it has not by then.
pub fn waitIdle(c: *Ctrl, timeout_ns: u64) bool {
    const end = Io.Timestamp.now(c.io, .awake).toNanoseconds() + @as(i96, timeout_ns);
    c.msg_mutex.lockUncancelable(c.io);
    defer c.msg_mutex.unlock(c.io);
    while (c.busy or c.msgs.items.len != 0) {
        const left = end - Io.Timestamp.now(c.io, .awake).toNanoseconds();
        if (left <= 0) return false;
        c.msg_cv.waitTimeout(c.io, &c.msg_mutex, .{ .duration = .{ .raw = .fromNanoseconds(left), .clock = .awake } }) catch {};
    }
    return true;
}

/// Changes the store from the control thread, outside of an event.
pub fn storeWriteBegin(c: *Ctrl) *entities.Store {
    c.store_lock.lockUncancelable(c.io);
    return &c.store;
}

pub fn storeWriteEnd(c: *Ctrl) void {
    c.store_lock.unlock(c.io);
}

/// Takes the queued messages, waiting for some; null once told to quit
/// and none are left.
fn popMsgs(c: *Ctrl, arena: Allocator) Allocator.Error!?[]Msg {
    c.msg_mutex.lockUncancelable(c.io);
    defer c.msg_mutex.unlock(c.io);
    while (c.msgs.items.len == 0) {
        if (c.quit) return null;
        c.msg_cv.waitUncancelable(c.io, &c.msg_mutex);
    }
    const out = try arena.alloc(Msg, c.msgs.items.len);
    for (out, c.msgs.items) |*d, s| d.* = try s.clone(arena);
    c.msgs.clearRetainingCapacity();
    _ = c.msg_arena.reset(.retain_capacity);
    c.busy = true;
    return out;
}

/// `d_ctrl_thread__entry_point`.
fn entryPoint(c: *Ctrl) void {
    c.dmn.ctrlBegin();
    var scratch_state = std.heap.ArenaAllocator.init(c.gpa);
    defer scratch_state.deinit();
    while (true) {
        _ = scratch_state.reset(.retain_capacity);
        const scratch = scratch_state.allocator();
        const msgs = (c.popMsgs(scratch) catch |err| {
            c.reportError(err);
            continue;
        }) orelse break;
        c.dmn.exclusiveAccessBegin();
        c.run_state.store(true, .release);
        for (msgs) |*m| {
            c.handleMsg(scratch, m) catch |err| c.reportError(err);
        }
        c.run_state.store(false, .release);
        c.dmn.exclusiveAccessEnd();
        c.bumpGens();
        c.msg_mutex.lockUncancelable(c.io);
        c.busy = false;
        c.msg_cv.broadcast(c.io);
        c.msg_mutex.unlock(c.io);
        // it changes what is shown with no event to say so
        for (msgs) |m| if (m.kind == .set_dump_image) if (c.wakeup_hook) |hook| hook(c.wakeup_ctx);
    }
}

fn reportError(c: *Ctrl, err: anyerror) void {
    c.pushEvents(&.{.{ .kind = .@"error", .string = @errorName(err) }}) catch {};
}

fn handleMsg(c: *Ctrl, arena: Allocator, m: *const Msg) !void {
    switch (m.kind) {
        .null => {},
        .launch => try ops.launch(c, arena, m),
        .attach => try ops.attach(c, arena, m),
        .open_crash_dump => try open_dump.open(c, arena, m),
        .write_crash_dump => try write_dump.write(c, arena, m),
        .kill => try ops.kill(c, arena, m),
        .kill_all => try ops.killAll(c, arena, m),
        .detach => try ops.detach(c, arena, m),
        .end => try ops.end(c, arena, m),
        .run => try run.run(c, arena, m),
        .single_step => try step.singleStep(c, arena, m),
        .set_user_entry_points => {
            _ = c.user_entry_points_arena.reset(.retain_capacity);
            const a = c.user_entry_points_arena.allocator();
            const list = try a.alloc([]const u8, m.entry_points.len);
            for (list, m.entry_points) |*d, s| d.* = try a.dupe(u8, s);
            c.user_entry_points = list;
        },
        .set_module_debug_info_path => try ops.setModuleDebugInfoPath(c, arena, m),
        .set_dump_image => try open_dump.setImage(c, arena, m),
        .freeze_thread => try c.pushEvents(&.{.{ .kind = .thread_frozen, .entity = m.entity }}),
        .thaw_thread => try c.pushEvents(&.{.{ .kind = .thread_thawed, .entity = m.entity }}),
    }
}

/// The debug-info key of a module: its debug-info path and that file's
/// time stamp; `d_dbgi_key_from_module`.
pub fn dbgiKeyFromModule(c: *Ctrl, module: *const entities.Entity) Allocator.Error!info.Key {
    const path = module.childFromKind(.debug_info_path) orelse return .zero;
    if (path.string.len == 0) return .zero;
    return c.di.keyFromPathTimestamp(path.string, path.timestamp);
}

/// What the code of a process, a thread or a module is for; null for what
/// is gone.
pub fn archOf(c: *Ctrl, entity: Handle) rstd.arch.Arch {
    const store = c.lockEntities();
    defer c.unlockEntities();
    return if (store.fromHandle(entity)) |e| e.arch else .null;
}

/// `d_ip_from_thread`.
pub fn ipFromThread(c: *Ctrl, thread: Handle) u64 {
    var block: rstd.arch.x64.RegBlock = .{};
    const got = c.readRegs(thread, &block) catch return 0;
    return if (got) block.rip else 0;
}

/// `d_sp_from_thread`.
pub fn spFromThread(c: *Ctrl, thread: Handle) u64 {
    var block: rstd.arch.x64.RegBlock = .{};
    const got = c.readRegs(thread, &block) catch return 0;
    return if (got) block.rsp else 0;
}

/// `d_process_write`: `src` written at `vaddr`, from any thread; the
/// memory's generation moves on where it was. Nothing is written to a crash
/// dump.
pub fn processWrite(c: *Ctrl, process: Handle, vaddr: u64, src: []const u8) bool {
    const ok = !types.isDump(process) and c.dmn.write(process, vaddr, src);
    if (ok) _ = c.mem_gen.fetchAdd(1, .acq_rel);
    return ok;
}

/// `d_thread_write_reg_block`: the registers' generation moves on where
/// they were written; never those of a crash dump.
pub fn threadWriteRegs(c: *Ctrl, thread: Handle, block: *const RegBlock) Allocator.Error!bool {
    const ok = !types.isDump(thread) and try c.dmn.writeRegs(thread, block);
    if (ok) _ = c.reg_gen.fetchAdd(1, .acq_rel);
    return ok;
}
