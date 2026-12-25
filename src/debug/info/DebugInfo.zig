//! The debug-info cache: a key per debug-info file (its path and time
//! stamp), and for each key opened the RDI found or made for it, mapped
//! and parsed on the workers of an artifact cache of its own. A port of
//! the RAD Debugger's `dbg_info` (`src/dbg_info/dbg_info.h`, `dbg_info.c`:
//! `di_init`, `di_key_from_path_timestamp`, `di_open`, `di_close`,
//! `di_rdi_from_key`, `di_get_events`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference's striped tables are one lock here, and its async tick a load
//! artifact per key (`load.zig`).

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const load = @import("load.zig");
const symbols_mod = @import("symbols.zig");

const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Atomic = std.atomic.Value;
const Key = types.Key;
const Event = types.Event;
const EventKind = types.EventKind;

const DebugInfo = @This();

/// How the cache converts and where it writes.
pub const Options = struct {
    /// The converter's command line before its own arguments: RIPTIDE's
    /// path and `rdi` (`riptide rdi`).
    converter: []const []const u8,
    /// Where an RDI goes when the folder of its PDB cannot be written; the
    /// reference's `%LOCALAPPDATA%\raddbg\rdis`, `defaultRdisDir`.
    rdis_dir: []const u8,
    /// Where PDBs fetched from symbol servers go; none fetched when empty.
    symbols_dir: []const u8 = "",
    /// A job object (a `HANDLE`) the converters are put in, or none.
    job: ?*anyopaque = null,
    /// The artifact cache's workers: a conversion holds one while it runs.
    workers: usize = 2,
    /// Logical processors, for the converters' thread counts; the
    /// machine's when 0.
    cpu_count: usize = 0,
    /// Called after an event is recorded, from the thread that records it;
    /// the window asks for a frame.
    wake: ?*const fn (ctx: ?*anyopaque) void = null,
    wake_ctx: ?*anyopaque = null,
};

/// A path and time stamp with its key; `DI_KeyPathNode`.
pub const KeyPath = struct {
    path: []const u8,
    min_timestamp: u64,
    key: Key,
};

/// An opened key and its RDI; `DI_Node`.
pub const Node = struct {
    key: Key,
    refcount: u64 = 0,
    /// Which opening of the key this is: the load artifact's generation.
    gen: u64,
    access_pt: artifact.AccessPt = .{},
    loaded: bool = false,
    working: bool = false,
    /// Asked for by a high-priority lookup before its conversion began.
    high_priority: bool = false,
    file: ?Io.File = null,
    map: ?Io.File.MemoryMap = null,
    /// The file's sections unpacked, where it had packed ones.
    unpacked: []u8 = &.{},
    /// Empty where the file did not read.
    parsed: rdi.Parsed = .{},
};

gpa: Allocator,
io: Io,
opts: Options,
cache: *artifact.Cache,
/// What loads an RDI on the cache's threads: the code that made this, as an
/// interface loaded later asks for loads too (#783).
create: artifact.CreateFn,
mutex: Io.Mutex = .init,
/// Broadcast when a node loads, when an access closes, and when a
/// conversion ends.
cv: Io.Condition = .init,
paths: std.ArrayList(KeyPath) = .empty,
nodes: std.AutoHashMapUnmanaged(Key, *Node) = .empty,
next_gen: u64 = 1,
load_gen: Atomic(u64) = .init(0),
load_count: Atomic(u64) = .init(0),
conversion_process_count: u64 = 0,
conversion_thread_count: u64 = 0,
events: std.ArrayList(Event) = .empty,
/// Strings of `opts`, the cache's own.
opts_arena: std.heap.ArenaAllocator,
/// The symbol path and its fetches, where `opts.symbols_dir` names a folder.
symbols: ?symbols_mod.Symbols = null,

pub const InitError = artifact.Cache.InitError;

/// `di_init`. `gpa` must be thread-safe.
pub fn init(gpa: Allocator, io: Io, opts: Options) InitError!*DebugInfo {
    const di = try gpa.create(DebugInfo);
    errdefer gpa.destroy(di);
    di.* = .{ .gpa = gpa, .io = io, .opts = opts, .cache = undefined, .create = load.create, .opts_arena = .init(gpa) };
    errdefer di.opts_arena.deinit();
    const a = di.opts_arena.allocator();
    const converter = try a.alloc([]const u8, opts.converter.len);
    for (converter, opts.converter) |*d, s| d.* = try a.dupe(u8, s);
    di.opts.converter = converter;
    di.opts.rdis_dir = try a.dupe(u8, opts.rdis_dir);
    di.opts.symbols_dir = try a.dupe(u8, opts.symbols_dir);
    if (opts.symbols_dir.len != 0) di.symbols = try .init(gpa, io, opts.symbols_dir);
    errdefer if (di.symbols) |*s| s.deinit();
    if (di.opts.cpu_count == 0) di.opts.cpu_count = std.Thread.getCpuCount() catch 1;
    di.cache = try artifact.Cache.init(gpa, io, .{ .workers = @max(1, opts.workers) });
    return di;
}

/// Stops the workers, ending the conversions they wait for, and lets go
/// of every RDI.
pub fn deinit(di: *DebugInfo) void {
    di.cache.deinit();
    var it = di.nodes.valueIterator();
    while (it.next()) |n| {
        di.release(n.*);
        di.gpa.destroy(n.*);
    }
    di.nodes.deinit(di.gpa);
    for (di.paths.items) |p| di.gpa.free(p.path);
    di.paths.deinit(di.gpa);
    for (di.events.items) |e| di.gpa.free(e.string);
    di.events.deinit(di.gpa);
    if (di.symbols) |*s| s.deinit();
    di.opts_arena.deinit();
    di.gpa.destroy(di);
}

/// `%LOCALAPPDATA%\riptide\rdis`, none without that variable.
pub fn defaultRdisDir(arena: Allocator, environ: *const std.process.Environ.Map) Allocator.Error!?[]const u8 {
    const local = environ.get("LOCALAPPDATA") orelse return null;
    return try Io.Dir.path.join(arena, &.{ local, "riptide", "rdis" });
}

/// The cache's clock, for deadlines.
pub fn nowUs(di: *DebugInfo) u64 {
    return di.cache.nowUs();
}

/// The key of the file at `path` no older than `min_timestamp`
/// (nanoseconds since the epoch); `di_key_from_path_timestamp`. The
/// reference's key from a PDB's GUID is a to-do there; the key is a hash
/// of the path and time stamp, as its fallback makes it.
pub fn keyFromPathTimestamp(di: *DebugInfo, path: []const u8, min_timestamp: u64) Allocator.Error!Key {
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    for (di.paths.items) |p| {
        if (std.mem.eql(u8, p.path, path) and min_timestamp <= p.min_timestamp) return p.key;
    }
    var key: Key = .{};
    if (path.len != 0) {
        key.u64[0] = std.hash.Wyhash.hash(min_timestamp, path);
        key.u64[1] = std.hash.Wyhash.hash(min_timestamp ^ 0x9e3779b97f4a7c15, path);
    }
    try di.paths.ensureUnusedCapacity(di.gpa, 1);
    di.paths.appendAssumeCapacity(.{ .path = try di.gpa.dupe(u8, path), .min_timestamp = min_timestamp, .key = key });
    return key;
}

/// The path and time stamp a key was made from, copied to `arena`.
pub fn pathFromKey(di: *DebugInfo, arena: Allocator, key: Key) Allocator.Error!?KeyPath {
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    for (di.paths.items) |p| {
        if (p.key.eql(key)) return .{ .path = try arena.dupe(u8, p.path), .min_timestamp = p.min_timestamp, .key = key };
    }
    return null;
}

/// Holds `key` open, its RDI loaded in the background; `di_open`.
pub fn open(di: *DebugInfo, key: Key) Allocator.Error!void {
    const gen = blk: {
        di.mutex.lockUncancelable(di.io);
        defer di.mutex.unlock(di.io);
        const gop = try di.nodes.getOrPut(di.gpa, key);
        if (gop.found_existing) {
            gop.value_ptr.*.refcount += 1;
            return;
        }
        const n = di.gpa.create(Node) catch |err| {
            di.nodes.removeByPtr(gop.key_ptr);
            return err;
        };
        n.* = .{ .key = key, .refcount = 1, .gen = di.next_gen };
        di.next_gen += 1;
        gop.value_ptr.* = n;
        break :blk n.gen;
    };
    // the reference's low-priority request
    try di.request(key, gen, false, 0);
}

/// Lets go of `key`, or of every hold on it with `force`; its RDI goes
/// once no access holds it; `di_close`.
pub fn close(di: *DebugInfo, key: Key, force: bool) void {
    const io = di.io;
    di.mutex.lockUncancelable(io);
    const n = di.nodes.get(key) orelse {
        di.mutex.unlock(io);
        return;
    };
    n.refcount = if (force) 0 else n.refcount -| 1;
    if (n.refcount != 0 or n.working) {
        // a node being loaded goes when its load is done
        di.mutex.unlock(io);
        return;
    }
    // the reference's `access_pt_is_expired` with no time and no updates
    while (n.access_pt.refcount.load(.acquire) != 0) {
        di.cv.waitTimeout(io, &di.mutex, .{ .duration = .{ .raw = .fromMilliseconds(50), .clock = .awake } }) catch {};
        // opened again meanwhile
        if (n.refcount != 0) {
            di.mutex.unlock(io);
            return;
        }
    }
    _ = di.nodes.remove(key);
    const was_loaded = n.loaded;
    di.mutex.unlock(io);
    if (was_loaded) {
        _ = di.load_count.fetchSub(1, .acq_rel);
        _ = di.load_gen.fetchAdd(1, .acq_rel);
    }
    di.release(n);
    di.gpa.destroy(n);
}

/// Moves on each time an RDI loads or goes; `di_load_gen`.
pub fn loadGen(di: *DebugInfo) u64 {
    return di.load_gen.load(.acquire);
}

/// `di_load_count`.
pub fn loadCount(di: *DebugInfo) u64 {
    return di.load_count.load(.acquire);
}

/// The keys of every path and time stamp asked about, in `arena`;
/// `di_push_all_loaded_keys`.
pub fn allLoadedKeys(di: *DebugInfo, arena: Allocator) Allocator.Error![]Key {
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    const out = try arena.alloc(Key, di.paths.items.len);
    for (out, di.paths.items) |*o, p| o.* = p.key;
    return out;
}

/// The RDI of `key`, held until `access` closes; null where the key is
/// not open, not loaded by `deadline_us` (`nowUs`'s clock), or did not
/// read; `di_rdi_from_key`.
pub fn rdiFromKey(di: *DebugInfo, access: *artifact.Access, key: Key, high_priority: bool, deadline_us: u64) Allocator.Error!?*const rdi.Parsed {
    const gen = blk: {
        di.mutex.lockUncancelable(di.io);
        defer di.mutex.unlock(di.io);
        const n = di.nodes.get(key) orelse return null;
        if (n.refcount == 0) return null;
        if (n.loaded) return try di.touch(access, n);
        if (high_priority) n.high_priority = true;
        break :blk n.gen;
    };
    try di.request(key, gen, high_priority, deadline_us);
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    const n = di.nodes.get(key) orelse return null;
    if (n.refcount == 0 or !n.loaded or n.gen != gen) return null;
    return try di.touch(access, n);
}

/// How far a key's RDI has come; `missing` where its load read nothing.
pub const LoadState = enum { closed, loading, missing, loaded };

/// `key`'s load state, without asking for its load: the cases of
/// `di_rdi_from_key`'s nil, waiting and parsed answers.
pub fn loadState(di: *DebugInfo, key: Key) LoadState {
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    const n = di.nodes.get(key) orelse return .closed;
    if (n.refcount == 0) return .closed;
    if (!n.loaded) return .loading;
    return if (n.parsed.raw_data.len == 0) .missing else .loaded;
}

/// The events since the last call, in `arena`; `di_get_events`.
pub fn takeEvents(di: *DebugInfo, arena: Allocator) Allocator.Error![]Event {
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    const out = try arena.alloc(Event, di.events.items.len);
    for (out, di.events.items) |*o, e| o.* = .{ .kind = e.kind, .string = try arena.dupe(u8, e.string) };
    for (di.events.items) |e| di.gpa.free(e.string);
    di.events.clearRetainingCapacity();
    return out;
}

/// Records an event; a failure to record one is not the load's.
pub fn pushEvent(di: *DebugInfo, kind: EventKind, string: []const u8) void {
    const s = di.gpa.dupe(u8, string) catch return;
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    di.events.append(di.gpa, .{ .kind = kind, .string = s }) catch di.gpa.free(s);
    if (di.opts.wake) |w| w(di.opts.wake_ctx);
}

/// Under the lock.
fn touch(di: *DebugInfo, access: *artifact.Access, n: *Node) Allocator.Error!?*const rdi.Parsed {
    try access.touch(&n.access_pt, &di.cv, di.nowUs(), di.cache.ticks().update_idx);
    return if (n.parsed.raw_data.len == 0) null else &n.parsed;
}

/// Asks the artifact cache for the load of `key`'s opening `gen`, and
/// waits for it until `deadline_us`.
fn request(di: *DebugInfo, key: Key, gen: u64, high_priority: bool, deadline_us: u64) Allocator.Error!void {
    var access: artifact.Access = .init(di.gpa);
    defer access.close(di.io);
    _ = try di.cache.get(&access, key.bytes(), .{
        .create = di.create,
        .ctx = di,
        .gen = gen,
        // the node, not the cache, says how long an RDI lives
        .evict_threshold_us = std.math.maxInt(u64),
        .flags = .{ .wait_for_fresh = true, .high_priority = high_priority },
    }, deadline_us);
}

/// Frees a node's mapping and buffers; not under the lock.
pub fn release(di: *DebugInfo, n: *Node) void {
    if (n.map) |*m| m.destroy(di.io);
    if (n.file) |f| f.close(di.io);
    di.gpa.free(n.unpacked);
    n.map = null;
    n.file = null;
    n.unpacked = &.{};
    n.parsed = .{};
}
