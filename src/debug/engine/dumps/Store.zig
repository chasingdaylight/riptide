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
const Image = @import("Image.zig");
const Mapped = @import("Mapped.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Handle = types.Handle;
const Dump = rstd.minidump.Dump;
const RegBlock = rstd.arch.x64.RegBlock;
const Store = @This();

pub const ModuleFile = struct {
    /// The image's path: beside the dump, or where the program had it.
    path: []const u8,
    image: ?Image = null,
    tls_index: u64 = 0,
};

/// One dump. Its process, then its threads and its modules, have the handles
/// from `first` on.
pub const Open = struct {
    first: u32,
    file: Mapped,
    dump: Dump,
    /// The strings of `modules`.
    arena: std.heap.ArenaAllocator,
    /// Beside `dump.modules`.
    modules: []ModuleFile,

    pub fn process(o: *const Open) Handle {
        return types.dumpHandle(o.first);
    }

    pub fn thread(o: *const Open, i: usize) Handle {
        return types.dumpHandle(o.first + 1 + @as(u32, @intCast(i)));
    }

    pub fn module(o: *const Open, i: usize) Handle {
        return types.dumpHandle(o.first + 1 + @as(u32, @intCast(o.dump.threads.len + i)));
    }

    /// How many handles it has.
    fn count(o: *const Open) u32 {
        return @intCast(1 + o.dump.threads.len + o.dump.modules.len);
    }

    fn threadIndex(o: *const Open, h: Handle) ?usize {
        const i = types.dumpNumber(h) -% o.first -% 1;
        return if (i < o.dump.threads.len) i else null;
    }

    fn moduleIndex(o: *const Open, h: Handle) ?usize {
        const i = types.dumpNumber(h) -% o.first -% 1 -% @as(u32, @intCast(o.dump.threads.len));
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
                const next = o.dump.nextReadable(at) orelse std.math.maxInt(u64);
                n = o.readImage(at, rest[0..@intCast(@min(rest.len, next - at))]);
            }
            if (n == 0) break;
            done += @intCast(n);
        }
        return done;
    }

    fn readImage(o: *const Open, vaddr: u64, dst: []u8) u64 {
        for (o.dump.modules, o.modules) |m, *f| {
            if (!m.range.contains(vaddr)) continue;
            const image = &(f.image orelse return 0);
            return image.read(m.range.min, vaddr - m.range.min, dst);
        }
        return 0;
    }

    /// The registers the thread has in the dump: for the one an exception
    /// stopped, those the exception found.
    pub fn regs(o: *const Open, i: usize) ?RegBlock {
        const t = &o.dump.threads[i];
        var block: RegBlock = .{};
        if (o.dump.exception) |e| if (e.thread_id == t.id and rstd.arch.x64.wincontext.read(&block, e.context)) return block;
        return if (rstd.arch.x64.wincontext.read(&block, t.context)) block else null;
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
/// `folder`. `file` is the store's where this gives no error.
pub fn add(s: *Store, file: Mapped, folder: []const u8) Dump.Error!*Open {
    const o = try s.gpa.create(Open);
    errdefer s.gpa.destroy(o);
    var dump: Dump = try .init(s.gpa, file.bytes);
    errdefer dump.deinit(s.gpa);
    o.* = .{ .first = s.next, .file = file, .dump = dump, .arena = .init(s.gpa), .modules = &.{} };
    errdefer {
        for (o.modules) |*m| if (m.image) |*i| i.close(s.gpa, s.io);
        o.arena.deinit();
    }
    const a = o.arena.allocator();
    const modules = try a.alloc(ModuleFile, dump.modules.len);
    for (modules, dump.modules) |*d, *m| d.* = .{ .path = m.path };
    o.modules = modules;
    for (modules, dump.modules) |*d, *m| {
        const beside = try a.print("{s}/{s}", .{ folder, Io.Dir.path.basenameWindows(m.path) });
        for ([_][]const u8{ beside, m.path }) |p| if (try Image.open(s.gpa, s.io, p, m)) |image| {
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

/// `d_process_read`: the count read from `vaddr` on.
pub fn read(s: *Store, process: Handle, vaddr: u64, dst: []u8) u64 {
    s.lock.lockSharedUncancelable(s.io);
    defer s.lock.unlockShared(s.io);
    const o = s.of(process) orelse return 0;
    return o.read(vaddr, dst);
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
        // no part of an image starts off a multiple of eight
        var next = std.mem.alignForward(u64, at + 1, 8);
        if (o) |x| next = @min(next, x.dump.nextReadable(at) orelse next) else next = vaddr + dst.len;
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
    const array = value(o, tlsRoot(o.dump.threads[t].teb)) orelse return null;
    return value(o, array +% o.modules[m].tls_index *% 8);
}

/// Where the thread of an x64 `teb` has the pointer to its TLS slots.
pub fn tlsRoot(teb: u64) u64 {
    return teb +% 0x58;
}

fn value(o: *const Open, vaddr: u64) ?u64 {
    var bytes: [8]u8 = undefined;
    return if (o.read(vaddr, &bytes) == 8) std.mem.readInt(u64, &bytes, .little) else null;
}
