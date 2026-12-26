//! For the tests: a made-up process's memory, 64 bytes at `base`, and a
//! scope whose process space reads and writes it.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");

const core = eval.core;

pub const base: u64 = 0x1000;
pub const space: core.Space = .{ .kind = core.SpaceKind.first_user_defined };

pub const Memory = struct {
    bytes: [64]u8 = @splat(0),
    writes: u32 = 0,
    arch: core.Arch = .x64,

    fn read(user: ?*anyopaque, _: core.Space, out: []u8, _: ?*core.SpaceRangeInfo, range: core.Range) bool {
        const m: *Memory = @ptrCast(@alignCast(user orelse return false));
        if (range.min < base or range.max > base + m.bytes.len) return false;
        @memcpy(out[0..@intCast(range.len())], m.bytes[@intCast(range.min - base)..@intCast(range.max - base)]);
        return true;
    }

    fn write(user: ?*anyopaque, _: core.Space, in: []const u8, range: core.Range) bool {
        const m: *Memory = @ptrCast(@alignCast(user orelse return false));
        if (range.min < base or range.max > base + m.bytes.len) return false;
        @memcpy(m.bytes[@intCast(range.min - base)..@intCast(range.max - base)], in[0..@intCast(range.len())]);
        m.writes += 1;
        return true;
    }

    /// A scope in `c` whose process is `m`, with one module over it.
    pub fn scope(m: *Memory, c: *eval.Ctx, a: std.mem.Allocator) core.Error!void {
        _ = try eval.scope.begin(c, a, .{
            .arch = m.arch,
            .ip_vaddr = base,
            .reg_space = .{ .kind = core.SpaceKind.first_user_defined + 1 },
            .process_space = space,
            .modules = &.{.{ .vaddr_range = .{ .min = 0, .max = 0x10000 }, .space = space }},
            .spaces = .{ .user = m, .read = read, .write = write },
        }, .{});
    }
};
