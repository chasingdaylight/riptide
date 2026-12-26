//! A debug info's load, computed on an artifact cache worker: the RDI's
//! path, whether it is stale, its conversion, and its mapping and parse.
//! The load tasks and wide parse of `di_async_tick` (`src/dbg_info/
//! dbg_info.c`) of the RAD Debugger at d33d0a49 (MIT; Epic Games Tools),
//! one key per computation; the reference's completion semaphore is the
//! wait for the converter's exit here.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const DebugInfo = @import("DebugInfo.zig");
const converter = @import("converter.zig");
const producer = @import("producer.zig");
const debug_link = @import("debug_link.zig");
const split_dwarf = @import("split_dwarf.zig");

const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Atomic = std.atomic.Value;
const Key = types.Key;

const mb: u64 = 1 << 20;

/// The load artifact's `CreateFn`: loads the key's opening `gen` into its
/// node; the artifact itself only marks the load done.
pub fn create(ctx: ?*anyopaque, key_bytes: []const u8, cancel: *const Atomic(bool), status: *artifact.Status, gen: *u64) artifact.Artifact {
    const di: *DebugInfo = @ptrCast(@alignCast(ctx orelse return .{}));
    run(di, Key.fromBytes(key_bytes), gen.*, cancel) catch {
        status.* = .failed;
    };
    return .{ .u64 = .{ gen.*, 1, 0, 0 } };
}

/// What a load maps and parses, until it is the node's.
const Loaded = struct {
    file: ?Io.File = null,
    map: ?Io.File.MemoryMap = null,
    unpacked: []u8 = &.{},
    parsed: rdi.Parsed = .{},
};

fn run(di: *DebugInfo, key: Key, gen: u64, cancel: *const Atomic(bool)) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(di.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // the node of this opening, unless another worker loads it or it went
    const high_priority = blk: {
        di.mutex.lockUncancelable(di.io);
        defer di.mutex.unlock(di.io);
        const n = di.nodes.get(key) orelse return;
        if (n.gen != gen or n.loaded or n.working) return;
        n.working = true;
        break :blk n.high_priority;
    };
    var loaded: Loaded = .{};
    defer commit(di, key, gen, &loaded);

    const kp = (try di.pathFromKey(arena, key)) orelse return;
    const og_path = kp.path;
    var og = analyze(di.io, og_path);
    // `og_is_downloading`: a missing file of the symbol cache is fetched first
    if (og.size == 0) if (di.symbols) |*s| if (try s.wants(og_path)) {
        di.pushEvent(.download_started, og_path);
        const got = try s.fetch(og_path, cancel);
        di.pushEvent(if (got) .download_ended else .download_failed, og_path);
        if (got) og = analyze(di.io, og_path);
    };

    // the RDI's path: the file itself, beside it, or in the cache folder
    var rdi_path = og_path;
    if (!og.is_rdi and og_path.len != 0) {
        rdi_path = try std.mem.concat(arena, u8, &.{ og_path, ".rdi" });
        if (!folderIsWritable(di.io, arena, rdi_path)) {
            Io.Dir.cwd().createDirPath(di.io, di.opts.rdis_dir) catch {};
            const name = try std.mem.concat(arena, u8, &.{ Io.Dir.path.basename(og_path), ".rdi" });
            rdi_path = try Io.Dir.path.join(arena, &.{ di.opts.rdis_dir, name });
        }
    }

    if (!og.is_rdi and try isStale(di.io, arena, rdi_path, og_path, kp.min_timestamp)) {
        if (og.size == 0) {
            di.pushEvent(.conversion_failed, rdi_path);
        } else {
            try convert(di, arena, .{ .key = key, .og_path = og_path, .og_size = og.size, .rdi_path = rdi_path, .high_priority = high_priority }, cancel);
        }
    }
    parse(di, rdi_path, &loaded);
}

/// What the original file is.
const Original = struct { size: u64 = 0, is_rdi: bool = false };

fn analyze(io: Io, path: []const u8) Original {
    if (path.len == 0) return .{};
    const file = Io.Dir.cwd().openFile(io, path, .{}) catch return .{};
    defer file.close(io);
    var out: Original = .{ .size = file.length(io) catch 0 };
    var magic: [8]u8 = undefined;
    const got = file.readPositionalAll(io, &magic, 0) catch 0;
    out.is_rdi = got == magic.len and std.mem.readInt(u64, &magic, .little) == rdi.format.magic;
    return out;
}

/// Whether a file can be made in `path`'s folder, the folders made first.
fn folderIsWritable(io: Io, arena: Allocator, path: []const u8) bool {
    const folder = Io.Dir.path.dirname(path) orelse ".";
    Io.Dir.cwd().createDirPath(io, folder) catch {};
    const probe = Io.Dir.path.join(arena, &.{ folder, "writability_test" }) catch return false;
    const f = Io.Dir.cwd().createFile(io, probe, .{}) catch return false;
    f.close(io);
    Io.Dir.cwd().deleteFile(io, probe) catch {};
    return true;
}

/// Older than `min_timestamp` or than a file with DWARF the original names,
/// missing, of another encoding version, or by an older converter of
/// RIPTIDE's.
fn isStale(io: Io, arena: Allocator, path: []const u8, og_path: []const u8, min_timestamp: u64) Allocator.Error!bool {
    const file = Io.Dir.cwd().openFile(io, path, .{}) catch return true;
    defer file.close(io);
    const st = file.stat(io) catch return true;
    if (timestampOf(st.mtime) < min_timestamp) return true;
    var header: rdi.format.Header = .{};
    const got = file.readPositionalAll(io, std.mem.asBytes(&header), 0) catch return true;
    if (got != @sizeOf(rdi.format.Header) or header.encoding_version != rdi.format.encoding_version) return true;
    return byOlderConverter(io, file, st.size) or try split_dwarf.changedAfter(arena, io, og_path, st.mtime) or try debug_link.changedAfter(arena, io, og_path, st.mtime);
}

fn byOlderConverter(io: Io, file: Io.File, size: u64) bool {
    const len = std.math.cast(usize, size) orelse return false;
    var map = file.createMemoryMap(io, .{ .len = len, .protection = .{ .read = true, .write = false }, .populate = false }) catch return false;
    defer map.destroy(io);
    const p = rdi.parse(map.memory[0..len]) catch return true;
    // ours are not packed
    if (p.hasCompressedSections()) return false;
    return producer.isOutdated(p.stringFromIdx(p.element(.top_level_info, 0).producer_name_string_idx));
}

/// A file time as the cache's time stamps count it: nanoseconds since the
/// epoch, 0 before it.
pub fn timestampOf(t: Io.Timestamp) u64 {
    return std.math.cast(u64, t.toNanoseconds()) orelse 0;
}

/// The converter's thread count for a file of `size` bytes, as the
/// reference counts them.
pub fn threadCount(cpu_count: usize, size: u64, high_priority: bool) u64 {
    var max: u64 = cpu_count / 2;
    if (!high_priority) max = @max(1, max / 2);
    const n: u64 = if (size <= 4 * mb) 1 else if (size <= 256 * mb) max / 4 else if (size <= 512 * mb) max / 3 else if (size <= 1024 * mb) max / 2 else max;
    return @max(1, n);
}

/// Converter threads that may run at once. The reference's half of the
/// processors, at least one here so that a one-processor machine converts.
pub fn maxThreads(cpu_count: usize) u64 {
    return @max(1, cpu_count / 2);
}

const Conversion = struct {
    key: Key,
    og_path: []const u8,
    og_size: u64,
    rdi_path: []const u8,
    high_priority: bool,
};

/// Runs the converter once threads are free for it, after letting go of
/// the other keys of the same file, whose RDI it overwrites.
fn convert(di: *DebugInfo, arena: Allocator, c: Conversion, cancel: *const Atomic(bool)) Allocator.Error!void {
    const io = di.io;
    const threads = threadCount(di.opts.cpu_count, c.og_size, c.high_priority);
    {
        di.mutex.lockUncancelable(io);
        defer di.mutex.unlock(io);
        while (di.conversion_thread_count + threads > maxThreads(di.opts.cpu_count)) {
            if (cancel.load(.acquire)) return;
            di.cv.waitTimeout(io, &di.mutex, .{ .duration = .{ .raw = .fromMilliseconds(100), .clock = .awake } }) catch {};
        }
        di.conversion_thread_count += threads;
        di.conversion_process_count += 1;
    }
    defer {
        di.mutex.lockUncancelable(io);
        di.conversion_thread_count -= threads;
        di.conversion_process_count -= 1;
        di.cv.broadcast(io);
        di.mutex.unlock(io);
    }

    // the most recent other keys of this path first, as the reference
    const keys = try othersOfPath(di, arena, c.og_path, c.key);
    var i = keys.len;
    while (i > 0) {
        i -= 1;
        di.close(keys[i], true);
    }

    const argv = try arena.alloc([]const u8, di.opts.converter.len + 3);
    @memcpy(argv[0..di.opts.converter.len], di.opts.converter);
    argv[di.opts.converter.len] = try std.mem.concat(arena, u8, &.{ "--out:", c.rdi_path });
    argv[di.opts.converter.len + 1] = try arena.print("--threads:{d}", .{threads});
    argv[di.opts.converter.len + 2] = c.og_path;
    di.pushEvent(.conversion_started, c.rdi_path);
    const outcome = converter.run(io, argv, di.opts.job, cancel);
    di.pushEvent(.conversion_ended, c.rdi_path);
    if (outcome != .done) di.pushEvent(.conversion_failed, c.rdi_path);
}

fn othersOfPath(di: *DebugInfo, arena: Allocator, path: []const u8, key: Key) Allocator.Error![]Key {
    di.mutex.lockUncancelable(di.io);
    defer di.mutex.unlock(di.io);
    var out: std.ArrayList(Key) = .empty;
    for (di.paths.items) |p| {
        if (std.mem.eql(u8, p.path, path) and !p.key.eql(key)) try out.append(arena, p.key);
    }
    return out.items;
}

/// Maps and parses the RDI at `path`, unpacking packed sections; leaves
/// `out` empty where it does not read.
fn parse(di: *DebugInfo, path: []const u8, out: *Loaded) void {
    const io = di.io;
    const file = Io.Dir.cwd().openFile(io, path, .{}) catch return;
    out.file = file;
    const size = std.math.cast(usize, file.length(io) catch return) orelse return;
    if (size == 0) return;
    out.map = file.createMemoryMap(io, .{ .len = size, .protection = .{ .read = true, .write = false }, .populate = false }) catch return;
    // zwanzig-disable-next-line optional-unwrap -- set on the line above
    const data = out.map.?.memory[0..size];
    var p = rdi.parse(data) catch return;
    if (p.hasCompressedSections()) {
        out.unpacked = p.decompressAlloc(di.gpa) catch return;
        p = rdi.parse(out.unpacked) catch return;
    }
    out.parsed = p;
}

/// Gives the node what was loaded, or frees it where the node went or was
/// closed meanwhile.
fn commit(di: *DebugInfo, key: Key, gen: u64, l: *Loaded) void {
    const io = di.io;
    di.mutex.lockUncancelable(io);
    var gone: ?*DebugInfo.Node = null;
    if (di.nodes.get(key)) |n| if (n.gen == gen) {
        n.working = false;
        if (n.refcount == 0) {
            _ = di.nodes.remove(key);
            gone = n;
        } else {
            n.file = l.file;
            n.map = l.map;
            n.unpacked = l.unpacked;
            n.parsed = l.parsed;
            n.loaded = true;
            l.* = .{};
            if (n.parsed.raw_data.len != 0) _ = di.load_gen.fetchAdd(1, .acq_rel);
            _ = di.load_count.fetchAdd(1, .acq_rel);
        }
    };
    di.cv.broadcast(io);
    di.mutex.unlock(io);
    if (gone) |n| di.gpa.destroy(n);
    var tmp: DebugInfo.Node = .{ .key = key, .gen = gen, .file = l.file, .map = l.map, .unpacked = l.unpacked };
    di.release(&tmp);
}
