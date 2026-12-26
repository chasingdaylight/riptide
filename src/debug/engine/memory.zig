//! A process's memory through the artifact cache: each 4 KiB page read on
//! a worker, kept with the version read before it, and slices of any range
//! put together from pages, with the bytes that could not be read and
//! those that changed. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_ctrl.c` (`d_data_from_process_vaddr_range`,
//! `d_memory_artifact_create`, `d_key_from_process_vaddr_range`,
//! `d_process_memory_slice_from_vaddr_range`, `d_process_memory_read`) at
//! d33d0a49 (MIT; Epic Games Tools). The reference keeps the bytes in its
//! content hash store, which rstd does not port; here a range's newest
//! bytes and the ones before are kept by its key while an artifact holds
//! it, as that store keeps a key's history.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const artifact = rstd.artifact;
const Handle = types.Handle;

pub const page_size: u64 = 4096;

/// What an artifact is computed from: a process, a range, and whether the
/// range ends at its first zero.
const Key = extern struct {
    process: Handle,
    min: u64,
    max: u64,
    zero_terminated: u64,
};

/// A key's newest bytes and those before; `refs` artifacts hold it.
const Entry = struct {
    cur: []u8 = &.{},
    prev: []u8 = &.{},
    read_once: bool = false,
    refs: u32 = 0,
};

/// The bytes read, by key, and the key each artifact holds.
pub const Store = struct {
    gpa: Allocator,
    io: Io,
    mutex: Io.Mutex = .init,
    entries: std.AutoHashMapUnmanaged(Key, Entry) = .empty,
    holders: std.AutoHashMapUnmanaged(u64, Key) = .empty,
    next_holder: u64 = 1,

    pub fn init(gpa: Allocator, io: Io) Store {
        return .{ .gpa = gpa, .io = io };
    }

    pub fn deinit(s: *Store) void {
        var it = s.entries.valueIterator();
        while (it.next()) |e| {
            s.gpa.free(e.cur);
            s.gpa.free(e.prev);
        }
        s.entries.deinit(s.gpa);
        s.holders.deinit(s.gpa);
    }

    /// An artifact's hold on `key`, with `data` (the gpa's) as its newest
    /// bytes where given.
    fn hold(s: *Store, key: Key, data: ?[]u8) Allocator.Error!u64 {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        try s.holders.ensureUnusedCapacity(s.gpa, 1);
        const gop = try s.entries.getOrPut(s.gpa, key);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const e = gop.value_ptr;
        if (data) |d| {
            s.gpa.free(e.prev);
            e.prev = e.cur;
            e.cur = d;
            e.read_once = true;
        }
        e.refs += 1;
        const id = s.next_holder;
        s.next_holder += 1;
        s.holders.putAssumeCapacity(id, key);
        return id;
    }

    /// Whether bytes of `key` were ever kept; the reference's history.
    fn hasHistory(s: *Store, key: Key) bool {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        const e = s.entries.get(key) orelse return false;
        return e.read_once;
    }

    /// Copies of the newest bytes of `key` and those before, in `arena`.
    fn copy(s: *Store, arena: Allocator, key: Key) Allocator.Error!struct { cur: []const u8, prev: []const u8 } {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        const e = s.entries.get(key) orelse return .{ .cur = "", .prev = "" };
        return .{ .cur = try arena.dupe(u8, e.cur), .prev = try arena.dupe(u8, e.prev) };
    }

    /// An artifact let go; the key's bytes go with the last.
    fn release(s: *Store, id: u64) void {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        const kv = s.holders.fetchRemove(id) orelse return;
        const e = s.entries.getPtr(kv.value) orelse return;
        e.refs -= 1;
        if (e.refs != 0) return;
        s.gpa.free(e.cur);
        s.gpa.free(e.prev);
        _ = s.entries.remove(kv.value);
    }
};

/// `d_data_from_process_vaddr_range`: as much as reads, from the calling
/// thread.
pub fn dataFromRange(c: *Ctrl, arena: Allocator, process: Handle, min: u64, max: u64) Allocator.Error![]u8 {
    if (max <= min) return &.{};
    const buf = try arena.alloc(u8, @intCast(max - min));
    const got = c.read(process, min, buf);
    return buf[0..@intCast(got)];
}

/// `d_memory_artifact_create`.
pub fn create(ctx: ?*anyopaque, key_bytes: []const u8, cancel: *const std.atomic.Value(bool), status: *artifact.Status, gen: *u64) artifact.Artifact {
    _ = cancel;
    // zwanzig-disable-next-line optional-unwrap -- the lookups always pass the engine
    const c: *Ctrl = @ptrCast(@alignCast(ctx.?));
    var key: Key = undefined;
    @memcpy(std.mem.asBytes(&key), key_bytes[0..@sizeOf(Key)]);

    // at most 1 GiB, and never past the end of the address space
    const min = key.min;
    const max = @min(@max(key.max, min), min + @min(std.math.maxInt(u64) - min, 1 << 30));
    const size = max - min;
    const pre_gen = c.memGen();
    var data: []u8 = &.{};
    defer c.gpa.free(data);
    var got: u64 = 0;
    if (size != 0) {
        data = c.gpa.alloc(u8, @intCast(size)) catch {
            status.* = .failed;
            return .{};
        };
        // a large range that fails is halved until something reads
        var retry_max = max;
        const retry_limit: usize = if (size > page_size) 64 else 0;
        for (0..retry_limit + 1) |_| {
            got = c.read(key.process, min, data[0..@intCast(retry_max - min)]);
            if (got != 0 or retry_max <= min) break;
            const diff = (retry_max - min) / 2;
            retry_max = std.mem.alignBackward(u64, retry_max - diff, page_size);
            if (diff == 0) break;
        }
        if (got < size) @memset(data[@intCast(got)..], 0);
    }
    var kept = got;
    if (key.zero_terminated != 0) kept = std.mem.findScalar(u8, data[0..@intCast(got)], 0) orelse got;
    const post_gen = c.memGen();

    // retry on generation tearing, holding nothing
    if (pre_gen != post_gen) {
        status.* = .need_retry;
        return .{};
    }
    var submit: ?[]u8 = null;
    if ((kept > 0 or !c.pages.hasHistory(key)) and got != 0) {
        submit = c.gpa.dupe(u8, data[0..@intCast(kept)]) catch {
            status.* = .failed;
            return .{};
        };
    }
    const id = c.pages.hold(key, submit) catch {
        if (submit) |s| c.gpa.free(s);
        status.* = .failed;
        return .{};
    };
    if (submit != null) {
        gen.* = pre_gen;
        if (c.wakeup_hook) |hook| hook(c.wakeup_ctx);
    }
    return .{ .u64 = .{ id, 0, 0, 0 } };
}

/// `d_memory_artifact_destroy`.
pub fn destroy(ctx: ?*anyopaque, a: artifact.Artifact) void {
    // zwanzig-disable-next-line optional-unwrap -- the lookups always pass the engine
    const c: *Ctrl = @ptrCast(@alignCast(ctx.?));
    c.pages.release(a.u64[0]);
}

/// `d_key_from_process_vaddr_range`: whether what is kept for the range
/// is of an older generation.
fn request(c: *Ctrl, access: *artifact.Access, key: Key, wait_for_fresh: bool, deadline_us: u64) Allocator.Error!bool {
    const got = try c.cache.get(access, std.mem.asBytes(&key), .{
        .create = c.makers.memory.create,
        .destroy = c.makers.memory.destroy,
        .ctx = c,
        .slots_count = 2048,
        .gen = c.memGen(),
        .evict_threshold_us = 10_000_000,
        .flags = .{ .high_priority = true, .wait_for_fresh = wait_for_fresh },
    }, deadline_us);
    return got.stale;
}

/// `D_ProcessMemorySlice`: `data` covers the range asked for; the flags
/// have a bit per byte.
pub const Slice = struct {
    data: []const u8 = "",
    byte_bad_flags: []const u64 = &.{},
    byte_changed_flags: []const u64 = &.{},
    stale: bool = false,
    any_byte_bad: bool = false,
    any_byte_changed: bool = false,
};

/// `d_process_memory_slice_from_vaddr_range`: empty for a range over
/// 256 MiB or past the user address space, but of a guest and in a
/// kernel's dump, whose kernel is at the top.
pub fn slice(c: *Ctrl, arena: Allocator, process: Handle, min: u64, max: u64, wait_for_fresh: bool, deadline_us: u64) Allocator.Error!Slice {
    const limit: u64 = if (c.machines.hasKernel(process)) std.math.maxInt(u64) - page_size else 0x000F_FFFF_FFFF_FFFF;
    if (!(max > min and max - min <= 256 << 20 and min <= limit and max <= limit)) return .{};
    var access: artifact.Access = .init(c.gpa);
    defer access.close(c.io);
    const size: usize = @intCast(max - min);
    const words = (size + 63) / 64;
    const out = try arena.alloc(u8, size);
    const bad = try arena.alloc(u64, words);
    const changed = try arena.alloc(u64, words);
    @memset(out, 0);
    @memset(bad, 0);
    @memset(changed, 0);
    var result: Slice = .{};
    // a crash dump's bytes do not change, nor end at pages
    if (types.isDump(process)) {
        c.machines.dumps.readSparse(process, min, out, bad);
        for (bad) |w| result.any_byte_bad = result.any_byte_bad or w != 0;
        result.data = out;
        result.byte_bad_flags = bad;
        result.byte_changed_flags = changed;
        return result;
    }

    var page = std.mem.alignBackward(u64, min, page_size);
    const page_max = std.mem.alignForward(u64, max, page_size);
    while (page < page_max) : (page += page_size) {
        const key: Key = .{ .process = process, .min = page, .max = page + page_size, .zero_terminated = 0 };
        if (try request(c, &access, key, wait_for_fresh, deadline_us)) result.stale = true;
        const got = try c.pages.copy(arena, key);
        const lo = @max(page, min);
        const hi = @min(page + page_size, max);
        var vaddr = lo;
        while (vaddr < hi) : (vaddr += 1) {
            const i: usize = @intCast(vaddr - page);
            const at: usize = @intCast(vaddr - min);
            const bit = @as(u64, 1) << @intCast(at % 64);
            if (i >= got.cur.len) {
                bad[at / 64] |= bit;
                continue;
            }
            out[at] = got.cur[i];
            const last: u8 = if (i < got.prev.len) got.prev[i] else 0;
            if (last != got.cur[i]) changed[at / 64] |= bit;
        }
    }
    result.data = out;
    result.byte_bad_flags = bad;
    result.byte_changed_flags = changed;
    for (bad) |w| result.any_byte_bad = result.any_byte_bad or w != 0;
    for (changed) |w| result.any_byte_changed = result.any_byte_changed or w != 0;
    return result;
}

/// `d_process_memory_read`: whether all of the range read into `out`;
/// `stale` is set where a page is of an older generation.
pub fn read(c: *Ctrl, process: Handle, min: u64, out: []u8, stale: ?*bool, deadline_us: u64) Allocator.Error!bool {
    var arena_state = std.heap.ArenaAllocator.init(c.gpa);
    defer arena_state.deinit();
    const s = try slice(c, arena_state.allocator(), process, min, min +| out.len, false, deadline_us);
    const good = s.data.len >= out.len and !s.any_byte_bad;
    if (good) @memcpy(out, s.data[0..out.len]);
    if (s.stale) {
        if (stale) |p| p.* = true;
    }
    return good;
}
