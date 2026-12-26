//! The threads' registers, as last read while the debuggees were stopped:
//! any thread reads them, and a stale copy where they cannot be read now.
//! Ported from the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c` ("Thread
//! Register Cache", `d_cached_reg_block_from_thread`,
//! `d_cached_ip_from_thread`, `d_cached_sp_from_thread`) at d33d0a49 (MIT;
//! Epic Games Tools), for x64 threads; a mutex guards a map rather than
//! striped slots.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const RegBlock = rstd.arch.x64.RegBlock;
const Handle = types.Handle;
const Machines = @import("Machines.zig");

const Node = struct { block: RegBlock = .{}, reg_gen: u64 = std.math.maxInt(u64) };

/// `D_ThreadRegCache`.
pub const Cache = struct {
    gpa: Allocator,
    io: Io,
    mutex: Io.Mutex = .init,
    map: std.AutoHashMapUnmanaged(Handle, Node) = .empty,

    pub fn init(gpa: Allocator, io: Io) Cache {
        return .{ .gpa = gpa, .io = io };
    }

    pub fn deinit(c: *Cache) void {
        c.map.deinit(c.gpa);
    }

    /// `d_cached_reg_block_from_thread`: read anew when `reg_gen` moved on
    /// since the last read and the machine lets this thread read; otherwise
    /// the copy kept, zeros for a thread never read.
    pub fn get(c: *Cache, machines: *Machines, thread: Handle, reg_gen: u64) Allocator.Error!RegBlock {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        const gop = try c.map.getOrPut(c.gpa, thread);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const node = gop.value_ptr;
        if (node.reg_gen != reg_gen) {
            var fresh: RegBlock = .{};
            if (try machines.readRegs(thread, &fresh)) {
                node.block = fresh;
                node.reg_gen = reg_gen;
            }
        }
        return node.block;
    }

    /// Forgets a thread that ended.
    pub fn evict(c: *Cache, thread: Handle) void {
        c.mutex.lockUncancelable(c.io);
        defer c.mutex.unlock(c.io);
        _ = c.map.remove(thread);
    }
};
