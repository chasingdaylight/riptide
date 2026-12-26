//! The target behind a gdb server (#820), one at a time: `Machines`'s third
//! side. As with the local ones, only the control thread reads and writes it
//! while it handles messages.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("../types.zig");
const Conn = @import("Conn.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const demon = rstd.demon;
const Handle = types.Handle;
const RegBlock = rstd.arch.x64.RegBlock;
const Remote = @This();

pub const Params = Conn.Params;
pub const pid = Conn.pid;

const page_size = 4096;

gpa: Allocator,
io: Io,
/// The control thread changes it, exclusively; others use it shared.
lock: Io.RwLock = .init,
conn: ?*Conn = null,
/// The connections made so far.
count: u32 = 0,
/// The control thread, while it alone may ask; 0 otherwise.
alone: std.atomic.Value(std.Thread.Id) = .init(0),
halt_asked: std.atomic.Value(bool) = .init(false),

pub fn init(gpa: Allocator, io: Io) Remote {
    return .{ .gpa = gpa, .io = io };
}

pub fn deinit(r: *Remote) void {
    if (r.conn) |c| c.close();
}

pub fn accessBegin(r: *Remote) void {
    r.lock.lockUncancelable(r.io);
    defer r.lock.unlock(r.io);
    r.alone.store(std.Thread.getCurrentId(), .release);
}

pub fn accessEnd(r: *Remote) void {
    r.lock.lockUncancelable(r.io);
    defer r.lock.unlock(r.io);
    r.alone.store(0, .release);
    r.halt_asked.store(false, .release);
}

/// Whether there is a target.
pub fn has(r: *const Remote) bool {
    return r.conn != null;
}

/// The process of a new connection; null where there is none, `why` saying
/// what for, in `arena`.
pub fn connect(r: *Remote, arena: Allocator, p: Params, why: *[]const u8) Allocator.Error!?Handle {
    if (r.conn != null) {
        why.* = "another gdb target is debugged";
        return null;
    }
    r.count += 1;
    const c = try Conn.open(r.gpa, r.io, arena, r.count, p, why) orelse return null;
    r.lock.lockUncancelable(r.io);
    defer r.lock.unlock(r.io);
    r.conn = c;
    return c.processHandle();
}

/// The target of `h`, from the control thread.
fn of(r: *Remote, h: Handle) ?*Conn {
    const c = r.conn orelse return null;
    return if (c.gen == h.gen) c else null;
}

pub fn kill(r: *Remote, process: Handle) bool {
    const c = r.of(process) orelse return false;
    c.kill();
    return true;
}

pub fn detach(r: *Remote, process: Handle) bool {
    const c = r.of(process) orelse return false;
    c.detach();
    return true;
}

pub fn run(r: *Remote, arena: Allocator, ctrls: demon.RunCtrls) Allocator.Error![]demon.Event {
    const c = r.conn orelse return &.{};
    const evs = try c.run(arena, ctrls, &r.halt_asked);
    for (evs) |e| if (e.kind == .halt) r.halt_asked.store(false, .release);
    if (c.isOver()) {
        r.lock.lockUncancelable(r.io);
        defer r.lock.unlock(r.io);
        r.conn = null;
        c.close();
    }
    return evs;
}

/// Whether the target is asked to stop; one between two runs of a message
/// stops with the next.
pub fn halt(r: *Remote) bool {
    if (r.alone.load(.acquire) == 0) return false;
    r.halt_asked.store(true, .release);
    return true;
}

/// Whether the calling thread may ask now, the lock held.
fn may(r: *Remote) bool {
    const id = r.alone.load(.acquire);
    return id == 0 or id == std.Thread.getCurrentId();
}

pub fn read(r: *Remote, process: Handle, vaddr: u64, dst: []u8) u64 {
    r.lock.lockSharedUncancelable(r.io);
    defer r.lock.unlockShared(r.io);
    const c = r.of(process) orelse return 0;
    return if (r.may()) c.read(vaddr, dst) else 0;
}

/// Not shared, since it takes the traps out of where it writes.
pub fn write(r: *Remote, process: Handle, vaddr: u64, src: []const u8) bool {
    r.lock.lockUncancelable(r.io);
    defer r.lock.unlock(r.io);
    const c = r.of(process) orelse return false;
    return r.may() and c.write(vaddr, src);
}

/// The page of `vaddr` where it reads, else the image where that comes
/// after: the protocol does not say what memory there is.
pub fn nextReadable(r: *Remote, process: Handle, vaddr: u64) ?demon.Range {
    r.lock.lockSharedUncancelable(r.io);
    defer r.lock.unlockShared(r.io);
    const c = r.of(process) orelse return null;
    if (!r.may()) return null;
    var byte: [1]u8 = undefined;
    const end = std.mem.alignBackward(u64, vaddr, page_size) +| page_size;
    if (vaddr < end and c.read(vaddr, &byte) == 1) return .{ .min = vaddr, .max = end };
    return if (vaddr < c.range.min) c.range else null;
}

pub fn readRegs(r: *Remote, thread: Handle, dst: *RegBlock) Allocator.Error!bool {
    r.lock.lockSharedUncancelable(r.io);
    defer r.lock.unlockShared(r.io);
    const c = r.of(thread) orelse return false;
    return r.may() and try c.readRegs(thread, dst);
}

pub fn writeRegs(r: *Remote, thread: Handle, src: *const RegBlock) Allocator.Error!bool {
    r.lock.lockSharedUncancelable(r.io);
    defer r.lock.unlockShared(r.io);
    const c = r.of(thread) orelse return false;
    return r.may() and try c.writeRegs(thread, src);
}
