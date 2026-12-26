//! The crash dumps open: a dump's process, threads and modules by handle,
//! and its memory and registers read as a stopped program's are, from any
//! thread. Ported from the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! (`D_DumpCache`, and the dump half of `d_process_read` and
//! `d_thread_read_reg_block`) at d33d0a49 (MIT; Epic Games Tools). Memory a
//! dump leaves out is read from the image's file where that is the one the
//! program had; the reference has nothing there.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("../types.zig");
const info = @import("../../info/__root__.zig");
const places = @import("places.zig");
const Dump = @import("Dump.zig");
const Image = @import("Image.zig");
const ImageFetcher = @import("ImageFetcher.zig");
const Mapped = @import("../../Mapped.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Handle = types.Handle;
const Symbols = info.symbols.Symbols;
const RegBlock = rstd.arch.x64.RegBlock;
const Store = @This();

pub const ModuleFile = struct {
    /// The image's path: beside the dump, or where the program had it.
    path: []const u8,
    image: ?Image = null,
    tls_index: u64 = 0,
    /// It was asked for where it is nowhere on the machine.
    wanted: std.atomic.Value(bool) = .init(false),
    /// Its PDB was: a kernel dump's driver has it fetched when a call
    /// stack goes through it.
    debug_info_wanted: std.atomic.Value(bool) = .init(false),
};

/// One dump. Its process, then its threads and its modules, have the handles
/// from `first` on.
pub const Open = struct {
    first: u32,
    file: Mapped,
    dump: Dump,
    /// What the program's code is for.
    arch: rstd.arch.Arch,
    /// The strings of `modules`.
    arena: std.heap.ArenaAllocator,
    /// Beside `dump.modules`.
    modules: []ModuleFile,
    /// What fetches the images not here, once the dump is all there.
    fetcher: ?*ImageFetcher = null,

    pub fn process(o: *const Open) Handle {
        return types.dumpHandle(o.first);
    }

    pub fn thread(o: *const Open, i: usize) Handle {
        return types.dumpHandle(o.first + 1 + @as(u32, @intCast(i)));
    }

    pub fn module(o: *const Open, i: usize) Handle {
        return types.dumpHandle(o.first + 1 + @as(u32, @intCast(o.dump.threads + i)));
    }

    /// How many handles it has.
    fn count(o: *const Open) u32 {
        return @intCast(1 + o.dump.threads + o.dump.modules.len);
    }

    fn threadIndex(o: *const Open, h: Handle) ?usize {
        const i = types.dumpNumber(h) -% o.first -% 1;
        return if (i < o.dump.threads) i else null;
    }

    pub fn moduleIndex(o: *const Open, h: Handle) ?usize {
        const i = types.dumpNumber(h) -% o.first -% 1 -% @as(u32, @intCast(o.dump.threads));
        return if (i < o.dump.modules.len) i else null;
    }

    /// As much as reads from `vaddr` on: the dump's own bytes first.
    fn read(o: *const Open, vaddr: u64, dst: []u8) u64 {
        var done: usize = 0;
        while (done < dst.len) {
            const at = vaddr +| done;
            const rest = dst[done..];
            var n = o.dump.read(at, rest);
            if (n == 0) {
                // up to the next byte the dump has, which may be patched
                const next = o.dump.nextToTry(at);
                n = o.readImage(at, rest[0..@intCast(@min(rest.len, next - at))]);
            }
            if (n == 0) break;
            done += @intCast(n);
        }
        return done;
    }

    /// The first bytes at or past `vaddr` that the dump or a module's
    /// image may have.
    fn nextReadable(o: *const Open, vaddr: u64) ?rstd.demon.Range {
        var out: ?rstd.demon.Range = o.dump.nextRange(vaddr);
        for (o.dump.modules) |m| {
            if (m.range.max <= vaddr) continue;
            const min = @max(vaddr, m.range.min);
            const r = out orelse {
                out = .{ .min = min, .max = m.range.max };
                continue;
            };
            if (min < r.min) out = .{ .min = min, .max = @min(m.range.max, r.min) };
        }
        return out;
    }

    /// The first address past `vaddr`, which does not read, that may.
    fn nextToTry(o: *const Open, vaddr: u64) u64 {
        // no part of an image starts off a multiple of eight
        const step = std.mem.alignForward(u64, vaddr +| 1, 8);
        var next = @max(o.dump.nextToTry(vaddr), vaddr +| 1);
        for (o.dump.modules, o.modules) |m, *f| {
            if (m.range.contains(vaddr)) {
                next = @min(next, if (f.image != null) step else m.range.max);
            } else if (m.range.min > vaddr) next = @min(next, m.range.min);
        }
        return next;
    }

    fn readImage(o: *const Open, vaddr: u64, dst: []u8) u64 {
        for (o.dump.modules, o.modules, 0..) |m, *f, i| {
            if (!m.range.contains(vaddr)) continue;
            const image = &(f.image orelse {
                o.want(i);
                return 0;
            });
            return image.read(m.range.min, vaddr - m.range.min, dst);
        }
        return 0;
    }

    /// Asks for module `i`'s image, once.
    fn want(o: *const Open, i: usize) void {
        const f = o.fetcher orelse return;
        if (o.modules[i].image == null and !o.modules[i].wanted.swap(true, .acq_rel)) f.want(.{ .module = o.module(i), .what = .image });
    }

    /// Asks for module `i`'s PDB, once, where opening the dump did not.
    fn wantDebugInfo(o: *const Open, i: usize) void {
        const f = o.fetcher orelse return;
        if (o.dump.isKernel() and !o.modules[i].debug_info_wanted.swap(true, .acq_rel)) f.want(.{ .module = o.module(i), .what = .debug_info });
    }

    /// The registers the thread has in the dump: for the one an exception
    /// stopped, those the exception found.
    pub fn regs(o: *const Open, i: usize) ?RegBlock {
        return o.dump.regs(i);
    }

    /// The pointer to the thread's TLS slots, where its information block has
    /// it.
    pub fn tlsRoot(o: *const Open, i: usize) u64 {
        const at = o.dump.threadBlock(i);
        return if (at == 0) 0 else at +% @as(u64, if (o.arch == .x86) 0x2c else 0x58);
    }

    /// The end of the thread's stack.
    pub fn stackBase(o: *const Open, i: usize) u64 {
        return o.dump.stackEnd(i) orelse o.pointer(o.dump.threadBlock(i) +% 4) orelse 0;
    }

    /// The address at `vaddr`, of the program's size.
    fn pointer(o: *const Open, vaddr: u64) ?u64 {
        var bytes: [8]u8 = @splat(0);
        const n = o.arch.byteSize();
        return if (o.read(vaddr, bytes[0..n]) == n) std.mem.readInt(u64, &bytes, .little) else null;
    }

    fn deinit(o: *Open, gpa: Allocator, io: Io) void {
        for (o.modules) |*m| if (m.image) |*i| i.close(gpa, io);
        o.arena.deinit();
        o.dump.deinit(gpa);
        o.file.close(io);
    }
};

gpa: Allocator,
io: Io,
/// Written by the control thread only.
lock: Io.RwLock = .init,
list: std.ArrayList(*Open) = .empty,
next: u32 = 1,
fetcher: ?*ImageFetcher = null,

pub fn init(gpa: Allocator, io: Io) Store {
    return .{ .gpa = gpa, .io = io };
}

pub fn deinit(s: *Store) void {
    for (s.list.items) |o| s.free(o);
    s.list.deinit(s.gpa);
}

fn free(s: *Store, o: *Open) void {
    o.deinit(s.gpa, s.io);
    s.gpa.destroy(o);
}

/// The dump `file`, whose modules' images are looked for beside it first, in
/// `folder`, then where the dump says they were and where `symbols` has them.
/// `file` is the store's where this gives no error.
pub fn add(s: *Store, file: Mapped, folder: []const u8, symbols: ?*Symbols) Dump.Error!*Open {
    const o = try s.gpa.create(Open);
    errdefer s.gpa.destroy(o);
    var dump: Dump = try .init(s.gpa, file.bytes);
    errdefer dump.deinit(s.gpa);
    o.* = .{ .first = s.next, .file = file, .dump = dump, .arch = dump.programArch(), .arena = .init(s.gpa), .modules = &.{} };
    errdefer {
        for (o.modules) |*m| if (m.image) |*i| i.close(s.gpa, s.io);
        o.arena.deinit();
    }
    const a = o.arena.allocator();
    const modules = try a.alloc(ModuleFile, dump.modules.len);
    for (modules, dump.modules) |*d, *m| d.* = .{ .path = try places.localPath(a, m.path) };
    o.modules = modules;
    for (modules, dump.modules) |*d, *m| {
        for (try places.images(a, &dump, m, d.path, folder, symbols)) |p| if (try Image.open(s.gpa, s.io, p, m)) |image| {
            d.* = .{ .path = p, .image = image };
            break;
        };
    }
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    try s.list.append(s.gpa, o);
    s.next += o.count();
    return o;
}

/// Lets reads of `o` ask for the images it lacks.
pub fn fetchImages(s: *Store, o: *Open) void {
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    o.fetcher = s.fetcher;
}

/// A call stack goes through `module`: asks for its image where it is not
/// here and its unwind data is `missing`, and for its PDB; from any thread.
pub fn walked(s: *Store, module: Handle, missing: bool) void {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    const o = s.of(module) orelse return;
    const i = o.moduleIndex(module) orelse return;
    if (missing) o.want(i);
    o.wantDebugInfo(i);
}

/// What a symbol store knows an image by.
pub const ImageId = struct { name: []const u8, time_date_stamp: u32, size: u64 };

/// What the dump says of the image of `module`, in `arena`; null where the
/// dump is closed or has it.
pub fn imageId(s: *Store, arena: Allocator, module: Handle) Allocator.Error!?ImageId {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    const o = s.of(module) orelse return null;
    const i = o.moduleIndex(module) orelse return null;
    if (o.modules[i].image != null) return null;
    const m = &o.dump.modules[i];
    return .{ .name = try arena.dupe(u8, Io.Dir.path.basenameWindows(m.path)), .time_date_stamp = m.time_date_stamp, .size = m.range.len() };
}

/// Gives the module `i` of `o` the image at `path`; false where that is not
/// its image, or it has one.
pub fn setImage(s: *Store, o: *Open, i: usize, path: []const u8) Allocator.Error!bool {
    const f = &o.modules[i];
    if (f.image != null) return false;
    const image = try Image.open(s.gpa, s.io, path, &o.dump.modules[i]) orelse return false;
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    f.image = image;
    return true;
}

pub fn setTlsIndex(s: *Store, file: *ModuleFile, index: u32) void {
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    file.tls_index = index;
}

/// Closes the dump whose process is `process`, if it is open.
pub fn close(s: *Store, process: Handle) void {
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    for (s.list.items, 0..) |o, i| if (o.process().eql(process)) {
        _ = s.list.orderedRemove(i);
        return s.free(o);
    };
}

/// The dump of `h`, a handle of its process, a thread or a module. From
/// another thread than the control thread, with the lock held.
pub fn of(s: *const Store, h: Handle) ?*Open {
    if (!types.isDump(h)) return null;
    for (s.list.items) |o| if (types.dumpNumber(h) -% o.first < o.count()) return o;
    return null;
}

/// Whether `process` is the kernel of a machine.
pub fn isKernel(s: *Store, process: Handle) bool {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    return (s.of(process) orelse return false).dump.isKernel();
}

/// `d_process_read`: the count read from `vaddr` on.
pub fn read(s: *Store, process: Handle, vaddr: u64, dst: []u8) u64 {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    const o = s.of(process) orelse return 0;
    return o.read(vaddr, dst);
}

/// The first bytes at or past `vaddr` that may be read.
pub fn nextReadable(s: *Store, process: Handle, vaddr: u64) ?rstd.demon.Range {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    return (s.of(process) orelse return null).nextReadable(vaddr);
}

/// Reads what there is between `vaddr` and the end of `dst`, a bit set in
/// `bad` for each byte that is not there, whose value stays.
pub fn readSparse(s: *Store, process: Handle, vaddr: u64, dst: []u8, bad: []u64) void {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    const o = s.of(process);
    var i: usize = 0;
    while (i < dst.len) {
        const at = vaddr + i;
        const n: usize = if (o) |x| @intCast(x.read(at, dst[i..])) else 0;
        i += n;
        if (n != 0 or i == dst.len) continue;
        const next = if (o) |x| x.nextToTry(at) else vaddr + dst.len;
        const end: usize = @intCast(@min(next - vaddr, dst.len));
        while (i < end) : (i += 1) bad[i / 64] |= @as(u64, 1) << @intCast(i % 64);
    }
}

/// `d_thread_read_reg_block`.
pub fn readRegs(s: *Store, thread: Handle, dst: *RegBlock) bool {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    const o = s.of(thread) orelse return false;
    dst.* = o.regs(o.threadIndex(thread) orelse return false) orelse return false;
    return true;
}

/// Where `module`'s thread-local storage is for `thread`; the reference has
/// none for a dump.
pub fn moduleTlsVaddr(s: *Store, thread: Handle, module: Handle) ?u64 {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    const o = s.of(thread) orelse return null;
    const t = o.threadIndex(thread) orelse return null;
    const m = o.moduleIndex(module) orelse return null;
    const root = o.tlsRoot(t);
    if (root == 0) return null;
    const array = o.pointer(root) orelse return null;
    return o.pointer(array +% o.modules[m].tls_index *% o.arch.byteSize());
}
