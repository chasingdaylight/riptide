//! A stopped process for the evaluator's tests: memory and an x64
//! register block, both bytes the test supplies, read through the
//! evaluator's space hooks.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../__root__.zig");

const core = eval.core;
const Allocator = std.mem.Allocator;

pub const Process = struct {
    pub const Region = struct { addr: u64, bytes: []u8 };

    regions: std.ArrayList(Region) = .empty,
    regs: [@sizeOf(rstd.arch.x64.RegBlock)]u8 = @splat(0),
    gen: u64 = 1,

    pub const memory: core.Space = .{ .kind = core.SpaceKind.first_user_defined, .u64s = .{ 1, 0, 0 } };
    pub const registers: core.Space = .{ .kind = core.SpaceKind.first_user_defined, .u64s = .{ 2, 0, 0 } };

    /// `bytes` written at `addr`, in a region of their own.
    pub fn poke(p: *Process, a: Allocator, addr: u64, bytes: []const u8) Allocator.Error!void {
        try p.regions.append(a, .{ .addr = addr, .bytes = try a.dupe(u8, bytes) });
        p.gen += 1;
    }

    /// `v` written at `addr`, little-endian.
    pub fn pokeInt(p: *Process, a: Allocator, comptime T: type, addr: u64, v: T) Allocator.Error!void {
        var buf: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(T, &buf, v, .little);
        try p.poke(a, addr, &buf);
    }

    /// The register named `name` set to `v` (its low bytes where it is
    /// narrower).
    pub fn setReg(p: *Process, name: []const u8, v: u64) void {
        const info = rstd.arch.infoFromArch(.x64);
        const code = rstd.arch.regCodeFromName(info, name);
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, v, .little);
        _ = rstd.arch.writeRange(info, &p.regs, info.ranges[code], &buf);
        p.gen += 1;
    }

    pub fn hooks(p: *Process) eval.Ctx.SpaceHooks {
        return .{ .user = p, .gen = genHook, .read = readHook };
    }

    fn genHook(user: ?*anyopaque, space: core.Space) u64 {
        _ = space;
        const p: *Process = @ptrCast(@alignCast(user));
        return p.gen;
    }

    // a read is good where every byte of it is in one region
    fn readHook(user: ?*anyopaque, space: core.Space, out: []u8, info: ?*core.SpaceRangeInfo, range: core.Range) bool {
        _ = info;
        const p: *Process = @ptrCast(@alignCast(user));
        if (space.eql(registers)) {
            if (range.max > p.regs.len or range.min > range.max) return false;
            @memcpy(out[0..@intCast(range.len())], p.regs[@intCast(range.min)..@intCast(range.max)]);
            return true;
        }
        if (!space.eql(memory)) return false;
        var i = p.regions.items.len;
        while (i > 0) {
            i -= 1;
            const r = p.regions.items[i];
            if (r.addr <= range.min and range.max <= r.addr + r.bytes.len) {
                const off: usize = @intCast(range.min - r.addr);
                @memcpy(out[0..@intCast(range.len())], r.bytes[off..][0..@intCast(range.len())]);
                return true;
            }
        }
        return false;
    }
};
