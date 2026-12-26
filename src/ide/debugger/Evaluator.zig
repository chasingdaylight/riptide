//! The evaluator connected to the engine (#251): once a frame, an
//! evaluation scope for the selected frame of the stopped thread, its
//! modules and their debug info as the engine has them, read without
//! waiting, and its memory and registers read through the engine's
//! caches and written through it. Ported from the RAD Debugger's
//! `rd_frame` (`src/raddbg/raddbg_core.c`: "unpack basic evaluation
//! context", "produce all debug infos", "produce all eval modules", "build
//! base evaluation context") and its space hooks (`rd_eval_space_gen`,
//! `rd_eval_space_read`, `rd_eval_space_write`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. With
//! nothing stopped, the scope has no thread and no module, as the
//! reference's.

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const eval = @import("../../debug/eval/__root__.zig");
const project = @import("../../project/__root__.zig");
const call_stack_sets = @import("call_stack_sets.zig");
const cfg_sets = @import("cfg_sets.zig");
const cmd_sets = @import("cmd_sets.zig");
const collections = @import("collections.zig");
const dap_sets = @import("dap_sets.zig");
const Engine = @import("Engine.zig");
const entity_sets = @import("entity_sets.zig");
const frames = @import("frames.zig");
const info_tables = @import("info_tables.zig");
const snapshot = @import("snapshot.zig");
const stop_values = @import("stop_values.zig");
const spaces = @import("spaces.zig");
const viz_views = @import("viz_views/__root__.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const core = eval.core;
const Handle = debug.engine.Handle;
pub const RegBlock = rstd.arch.x64.RegBlock;

const Evaluator = @This();

/// The spaces of the scope: a process's memory and a thread's registers
/// (`D_EvalSpaceKind_Entity`), and the collections (`MetaQuery`).
pub const space_kind = struct {
    pub const memory: u64 = core.SpaceKind.first_user_defined;
    pub const registers: u64 = core.SpaceKind.first_user_defined + 1;
    pub const meta_query: u64 = core.SpaceKind.first_user_defined + 2;
    /// A frame of the call stack, by its index (`MetaCallStack`).
    pub const meta_call_stack: u64 = core.SpaceKind.first_user_defined + 3;
    /// A process, thread or module, and its member (`MetaCtrlEntity`).
    pub const meta_ctrl_entity: u64 = core.SpaceKind.first_user_defined + 4;
    /// A breakpoint or target of the project, and its member (`MetaCfg`).
    pub const meta_cfg: u64 = core.SpaceKind.first_user_defined + 5;
    /// A debug adapter's value, by its entry (#261).
    pub const meta_dap: u64 = core.SpaceKind.first_user_defined + 6;
    /// A command, by its number (`MetaCmd`, `cmd_sets.zig`).
    pub const meta_cmd: u64 = core.SpaceKind.first_user_defined + 7;
};

/// A frame of the call stack: its instruction, how deep in inlined
/// functions, its module's name and its function's.
pub const Frame = struct { ip: u64, inline_depth: u64, module: []const u8, procedure: []const u8 = "" };

const ThreadStack = struct { thread: Handle, frames: []const Frame };

/// What the scope is made for.
pub const Input = struct {
    engine: ?*Engine = null,
    process: Handle = .zero,
    thread: Handle = .zero,
    /// The selected frame's registers; null where nothing is stopped.
    regs: ?RegBlock = null,
    /// The selected frame's canonical frame address.
    cfa: u64 = 0,
    /// The call stack from the selected frame on, for what its function
    /// was given.
    callers: []const frames.Row = &.{},
    /// Infers that from the code where the debug information does not say
    /// (`infer_setting.zig`).
    infer: bool = true,
    /// The user's type views, then the project's, and whether the types of
    /// MSVC's C++ library have theirs.
    type_views: [2][]const eval.lenses.TypeView = .{ &.{}, &.{} },
    stl_type_views: bool = true,
    /// The project's watch expressions, for the `watches` collection.
    watches: []const []const u8 = &.{},
    /// The stopped thread's call stack, for the `call_stack` collection.
    frames: []const frames.Row = &.{},
    /// The engine whose processes, threads and modules the collections
    /// list, whether stopped or not; where null, `entities`.
    entity_engine: ?*Engine = null,
    entities: []const snapshot.Entity = &.{},
    /// The project's and the user's, for the `breakpoints`, `targets` and
    /// `file_path_maps` collections.
    entries: snapshot.Entries = .{},
    /// The breakpoint the last stop was at, by its number from 1; 0 for none.
    stop_breakpoint: u64 = 0,
    /// What the C++ exception the thread is stopped at threw.
    thrown: debug.engine.Thrown = .{},
    /// What the function the thread has stepped out of returned.
    returned: ?debug.engine.returned.Returned = null,
    /// A debug adapter's values, where one debugs: the collections are
    /// of them (`dap_sets.zig`).
    dap: ?*debug.dap.Values = null,
    /// What the code it debugs is for.
    dap_arch: rstd.arch.Arch = .x64,
    /// And the memory it reads.
    dap_memory: ?*debug.dap.Memory = null,
};

gpa: Allocator,
ctx: eval.Ctx,
/// What the scope points at, made again each time.
arena: std.heap.ArenaAllocator,
access: ?artifact.Access = null,
input: Input = .{},
/// The registers of the selected frame and of those it was called from,
/// without the inlined ones; a register space's second number is one's
/// index here.
frame_regs: []const RegBlock = &.{},
/// The call stack of `input`, as the `call_stack` collection reads it.
call_stack: []const Frame = &.{},
/// The names of what the stop left, before the locals.
stop_names: []const []const u8 = &.{},
/// Other threads' call stacks, found for their titles in this scope.
thread_stacks: std.ArrayList(ThreadStack) = .empty,
/// The entities and settings entries the collections list.
entities: []const snapshot.Entity = &.{},
cfgs: []const snapshot.Cfg = &.{},
/// The build the scope was made for.
stamp: ?u64 = null,
/// A module's debug info was not there yet.
pending: bool = false,
/// Memory read in this scope was not there yet, or was of an older
/// generation (for the agents' tools, #462).
stale: bool = false,
/// The visualizer's rules: those of the views a row can be.
rules: eval.viz.core.ExpandRuleTable = .empty,

pub fn init(gpa: Allocator) Evaluator {
    return .{ .gpa = gpa, .ctx = .init(gpa), .arena = .init(gpa) };
}

pub fn deinit(self: *Evaluator) void {
    if (self.access) |*a| self.closeAccess(a);
    self.ctx.deinit();
    self.arena.deinit();
}

fn closeAccess(self: *Evaluator, a: *artifact.Access) void {
    const e = self.input.engine orelse return;
    a.close(e.ctrl.io);
    self.access = null;
}

/// The evaluator of `c`'s hooks: the collections reach it there.
pub fn fromCtx(c: *const eval.Ctx) ?*Evaluator {
    const p = c.base.spaces.user orelse return null;
    return @ptrCast(@alignCast(p));
}

/// The space of a process's memory or a thread's registers.
pub fn spaceOf(kind: u64, h: Handle) core.Space {
    return .{ .kind = kind, .u64s = .{ @as(u64, h.gen) << 32 | h.index, 0, 0 } };
}

fn handleOf(space: core.Space) Handle {
    return .{ .index = @truncate(space.u64s[0]), .gen = @truncate(space.u64s[0] >> 32) };
}

/// The scope for `in`, made once for each `stamp`; the context, selected.
pub fn scope(self: *Evaluator, stamp: u64, in: Input) core.Error!*eval.Ctx {
    if (self.stamp == stamp) return &self.ctx;
    try self.begin(in);
    self.stamp = stamp;
    return &self.ctx;
}

/// Lets go of the debug info and memory the scope reads, at the end of a
/// frame as the reference does; the next `scope` makes it again.
pub fn release(self: *Evaluator) void {
    if (self.access) |*a| self.closeAccess(a);
    self.stamp = null;
}

/// Makes the scope again at the next `scope`, for a change it shows.
pub fn invalidate(self: *Evaluator) void {
    self.stamp = null;
}

/// Makes the scope again for `in`.
pub fn begin(self: *Evaluator, in: Input) core.Error!void {
    if (self.access) |*a| self.closeAccess(a);
    _ = self.arena.reset(.retain_capacity);
    self.pending = false;
    self.stale = false;
    const a = self.arena.allocator();
    self.input = in;
    self.rules = .empty;
    try viz_views.pushRules(a, &self.rules);
    // the project's may change before the next scope
    const watches = try a.alloc([]const u8, in.watches.len);
    for (watches, in.watches) |*d, w| d.* = try a.dupe(u8, w);
    self.input.watches = watches;
    self.input.thrown = .{};
    self.stop_names = &.{};
    self.input.type_views = .{ &.{}, &.{} };
    // the first that fits a type is its view
    const views = try std.mem.concat(a, eval.lenses.TypeView, &.{ in.type_views[0], in.type_views[1], &eval.zig_types.type_views });
    for (views) |*v| v.* = .{ .pattern = try a.dupe(u8, v.pattern), .expr = try a.dupe(u8, v.expr) };
    const fs = try a.alloc(Frame, in.frames.len);
    for (fs, in.frames) |*d, r| d.* = .{ .ip = r.regs.rip, .inline_depth = r.inline_depth, .module = try a.dupe(u8, r.place.module), .procedure = try a.dupe(u8, r.place.procedure) };
    self.call_stack = fs;
    self.thread_stacks = .empty;
    self.input.frames = &.{};
    const entry_frames = try self.callersOf(a, in);
    self.input.callers = &.{};
    if (in.entity_engine) |e| {
        const es = blk: {
            const store = e.ctrl.lockEntities();
            defer e.ctrl.unlockEntities();
            break :blk try snapshot.entitiesOf(a, store);
        };
        try self.moduleStates(e, es);
        self.entities = es;
    } else {
        const es = try a.dupe(snapshot.Entity, in.entities);
        for (es) |*x| {
            x.name = try a.dupe(u8, x.name);
            x.dbg_path = try a.dupe(u8, x.dbg_path);
        }
        self.entities = es;
    }
    self.input.entities = &.{};
    self.cfgs = try snapshot.cfgsOf(a, in.entries);
    self.input.entries = .{};
    const regs = in.regs orelse std.mem.zeroes(RegBlock);
    var modules: []const eval.scope.Module = &.{};
    var tls_base: u64 = 0;
    if (in.engine) |e| if (in.regs != null) {
        var ip_module: Handle = .zero;
        modules = try self.modulesOf(a, e, regs.rip, &ip_module);
        tls_base = try debug.engine.tls.cachedTlsVaddr(e.ctrl, in.thread, ip_module, 0, null);
    };
    const with_dap = in.dap != null and !in.process.eql(.zero);
    // an adapter says its modules without their debug info: all of the memory
    // it reads as one, for expressions without the program's names
    if (with_dap) modules = try a.dupe(eval.scope.Module, &.{.{ .vaddr_range = .{ .max = std.math.maxInt(u64) }, .space = spaceOf(space_kind.memory, in.process) }});
    const s = try eval.scope.begin(&self.ctx, a, .{
        .arch = if (with_dap) in.dap_arch else if (in.regs == null) .null else if (in.engine) |e| e.ctrl.archOf(in.thread) else .x64,
        .ip_vaddr = regs.rip,
        .reg_space = spaceOf(space_kind.registers, in.thread),
        .process_space = spaceOf(space_kind.memory, in.process),
        .modules = modules,
        .spaces = .{ .user = self, .gen = genHook, .read = readHook, .write = writeHook },
        .tls_base = tls_base,
        .cfa = in.cfa,
        .frames = entry_frames,
        .infer = in.infer,
    }, .{ .type_views = views, .hook_fallback = if (in.stl_type_views) eval.cpp_types.hookFromType else eval.zig_types.hookFromType });
    // zwanzig-disable-next-line optional-unwrap -- `scope.begin` always makes the macro map
    const macro_map = s.ir.macro_map.?;
    if (in.dap != null) try dap_sets.insert(&self.ctx, a, macro_map) else try collections.insert(&self.ctx, a, macro_map);
    try call_stack_sets.insert(&self.ctx, a, macro_map);
    try entity_sets.insert(&self.ctx, a, macro_map);
    try cfg_sets.insert(&self.ctx, a, macro_map);
    try cmd_sets.insert(&self.ctx, a, macro_map);
    try info_tables.insert(&self.ctx, a, macro_map);
    if (in.dap == null) self.stop_names = try stop_values.insert(&self.ctx, a, macro_map, in);
}

/// `in.callers` for the evaluator, their registers in `frame_regs`.
fn callersOf(self: *Evaluator, a: Allocator, in: Input) Allocator.Error![]const eval.entry_values.Frame {
    self.frame_regs = &.{};
    var out: std.ArrayList(eval.entry_values.Frame) = .empty;
    var regs: std.ArrayList(RegBlock) = .empty;
    var last: ?u64 = null;
    for (in.callers) |*r| {
        if (last == r.unwind_count) continue;
        last = r.unwind_count;
        var space = spaceOf(space_kind.registers, in.thread);
        space.u64s[1] = regs.items.len;
        try out.append(a, .{ .ip_vaddr = r.regs.rip, .in_call = r.unwind_count != 0, .cfa = r.cfa, .reg_space = space });
        try regs.append(a, r.regs);
    }
    self.frame_regs = regs.items;
    return out.items;
}

/// The process's modules, with the debug info `e` has loaded; the
/// one at `ip` in `ip_module`.
fn modulesOf(self: *Evaluator, a: Allocator, e: *Engine, ip: u64, ip_module: *Handle) Allocator.Error![]const eval.scope.Module {
    const Found = struct { m: eval.scope.Module, key: debug.info.Key };
    var found: std.ArrayList(Found) = .empty;
    {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        const p = store.fromHandle(self.input.process) orelse return &.{};
        var it = p.first;
        while (it) |m| : (it = m.next) {
            if (m.kind != .module) continue;
            if (m.vaddr_range.min <= ip and ip < m.vaddr_range.max) ip_module.* = m.handle;
            const path = if (m.childFromKind(.debug_info_path)) |d| d.string else "";
            try found.append(a, .{ .m = .{
                .vaddr_range = .{ .min = m.vaddr_range.min, .max = m.vaddr_range.max },
                .name = try a.dupe(u8, m.string),
                .dbg_info_path = try a.dupe(u8, path),
                .space = spaceOf(space_kind.memory, self.input.process),
                .namer = e.ctrl.modules.namer(m.handle),
            }, .key = try e.ctrl.dbgiKeyFromModule(m) });
        }
    }
    self.access = .init(e.ctrl.gpa);
    // zwanzig-disable-next-line optional-unwrap -- set on the line before
    const access = &self.access.?;
    const out = try a.alloc(eval.scope.Module, found.items.len);
    for (found.items, out) |f, *o| {
        o.* = f.m;
        if (f.key.isZero()) continue;
        if (try e.di.rdiFromKey(access, f.key, false, 0)) |r| o.rdi = r else if (e.di.loadState(f.key) == .loading) self.pending = true;
    }
    return out;
}

/// A thread's call stack for its title: the selected thread's, or another
/// stopped thread's as the engine unwinds it in the background, as the
/// reference's titles do; empty until it is there.
pub fn stackOf(self: *Evaluator, thread: Handle, process: Handle) Allocator.Error![]const Frame {
    if (thread.eql(self.input.thread)) return self.call_stack;
    for (self.thread_stacks.items) |t| if (t.thread.eql(thread)) return t.frames;
    const e = self.input.entity_engine orelse return &.{};
    if (self.input.regs == null) return &.{};
    const a = self.arena.allocator();
    const got = try frames.rowsOf(e, a, process, thread, false);
    if (got.stale) self.pending = true;
    const fs = try a.alloc(Frame, got.rows.len);
    for (fs, got.rows) |*d, r| d.* = .{ .ip = r.vaddr, .inline_depth = r.inline_depth, .module = r.place.module, .procedure = r.place.procedure };
    try self.thread_stacks.append(a, .{ .thread = thread, .frames = fs });
    return fs;
}

/// The modules' debug info states, each load asked for as the reference's
/// titles do (`rd_title_fstrs_from_ctrl_entity`).
fn moduleStates(self: *Evaluator, e: *Engine, es: []snapshot.Entity) Allocator.Error!void {
    var access: artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    for (es) |*x| {
        if (x.schema != .module) continue;
        const key = blk: {
            const store = e.ctrl.lockEntities();
            defer e.ctrl.unlockEntities();
            const m = store.fromHandle(x.handle) orelse continue;
            break :blk try e.ctrl.dbgiKeyFromModule(m);
        };
        if (key.isZero()) continue;
        _ = try e.di.rdiFromKey(&access, key, false, 0);
        x.dbg_state = e.di.loadState(key);
        if (x.dbg_state == .loading) self.pending = true;
    }
}

/// `rd_eval_space_gen`: the engine's memory or register generation.
fn genHook(user: ?*anyopaque, space: core.Space) u64 {
    const self: *Evaluator = @ptrCast(@alignCast(user orelse return 0));
    if (space.kind == space_kind.memory) if (self.input.dap_memory) |m| return m.version;
    const e = self.input.engine orelse return 0;
    return switch (space.kind) {
        space_kind.memory => e.ctrl.memGen(),
        space_kind.registers => e.ctrl.regGen(),
        else => 0,
    };
}

/// `rd_eval_space_read`: process memory through the engine's cache,
/// without waiting; registers from the selected frame's. Memory with bytes
/// that cannot be read fails, unless `info` is there to say which.
fn readHook(user: ?*anyopaque, space: core.Space, out: []u8, info: ?*core.SpaceRangeInfo, range: core.Range) bool {
    const self: *Evaluator = @ptrCast(@alignCast(user orelse return false));
    switch (space.kind) {
        space_kind.registers => {
            const selected = self.input.regs orelse return false;
            if (!handleOf(space).eql(self.input.thread)) return false;
            const n_frame = space.u64s[1];
            if (n_frame != 0 and n_frame >= self.frame_regs.len) return false;
            const regs = if (n_frame == 0) selected else self.frame_regs[@intCast(n_frame)];
            const bytes = std.mem.asBytes(&regs);
            if (range.min > range.max or range.max > bytes.len) return false;
            const n: usize = @intCast(range.len());
            @memcpy(out[0..n], bytes[@intCast(range.min)..][0..n]);
            return true;
        },
        space_kind.memory => {
            const m = self.input.dap_memory;
            if (self.input.engine == null and m == null) return false;
            return spaces.readMemory(self.gpa, self.input.engine, m, handleOf(space), out, info, range, &self.stale) catch false;
        },
        space_kind.meta_ctrl_entity => return entity_sets.read(self.entities, space, out, range),
        space_kind.meta_cfg => return cfg_sets.read(self.cfgs, space, out, range),
        space_kind.meta_dap => return dap_sets.read(self.input.dap, space, out, range),
        else => return false,
    }
}

/// `rd_eval_space_write`: a process's memory or a thread's registers,
/// through the engine. The settings' entries are written by the views.
fn writeHook(user: ?*anyopaque, space: core.Space, in: []const u8, range: core.Range) bool {
    const self: *Evaluator = @ptrCast(@alignCast(user orelse return false));
    if (space.kind == space_kind.memory) if (self.input.dap_memory) |m| return m.write(range.min, in[0..@intCast(@min(in.len, range.len()))]) catch false;
    const e = self.input.engine orelse return false;
    return switch (space.kind) {
        space_kind.memory => spaces.writeMemory(e, handleOf(space), in, range) catch false,
        // those of a caller are the unwinder's, not the thread's
        space_kind.registers => space.u64s[1] == 0 and spaces.writeRegs(e, handleOf(space), in, range) catch false,
        else => false,
    };
}
