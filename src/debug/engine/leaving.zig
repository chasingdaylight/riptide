//! What a thread's registers are where a frame's function has returned: its
//! caller's as unwinding finds them, and the value where the calling
//! convention has it (#869). RIPTIDE's own; the RAD Debugger leaves no
//! frame.

const std = @import("std");
const rstd = @import("rstd");
const Ctrl = @import("Ctrl.zig");
const Handle = @import("types.zig").Handle;
const memory = @import("memory.zig");
const returned = @import("returned.zig");
const ctrl_flow = @import("../disasm/ctrl_flow.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const RegBlock = rstd.arch.x64.RegBlock;

/// Larger functions are not decoded.
const max_code = 1 << 16;

/// Makes `regs`, the caller's, those a function leaves with nothing to
/// return: the direction flag clear and, in 32 bits, no x87 register used.
pub fn clean(regs: *RegBlock, arch: Arch) void {
    const direction_flag = 1 << 10;
    regs.rflags &= ~@as(u64, direction_flag);
    if (arch != .x86) return;
    regs.ftw = 0;
    regs.fsw &= ~(@as(u16, 7) << 11);
}

/// Puts `value`, its low bytes, where a function returns one as `how` says,
/// after `clean`; `how` is no object.
pub fn putValue(regs: *RegBlock, arch: Arch, how: returned.How, size: u32, value: u64) void {
    switch (how) {
        .integer => regs.rax = value,
        .integer_pair => {
            regs.rax = value & 0xffff_ffff;
            regs.rdx = value >> 32;
        },
        .float => {
            const info = rstd.arch.infoFromArch(arch);
            const xmm0 = regs.bytes()[info.ranges[rstd.arch.regCodeFromName(info, "xmm0")].min..][0..16];
            @memset(xmm0, 0);
            std.mem.writeInt(u64, xmm0[0..8], value, .little);
        },
        .float_x87 => {
            const v: f80 = if (size == 4) @as(f32, @bitCast(@as(u32, @truncate(value)))) else @as(f64, @bitCast(value));
            const info = rstd.arch.infoFromArch(arch);
            const st0 = regs.bytes()[info.ranges[rstd.arch.regCodeFromName(info, "st0")].min..][0..10];
            std.mem.writeInt(u80, st0, @bitCast(v), .little);
            // pushed on an empty stack
            regs.fsw |= 7 << 11;
            regs.ftw = 1 << 7;
        },
        .object => unreachable,
    }
}

/// How many bytes of its parameters the 32-bit function at `voff` of the
/// module at `base` takes off the stack as it returns; null where its code
/// does not say, or is not there.
pub fn takenOffStack(c: *Ctrl, arena: Allocator, process: Handle, p: *const rstd.rdi.Parsed, base: u64, voff: u64) Allocator.Error!?u64 {
    const procedure = p.procedureFromVoff(voff);
    if (procedure.root_scope_idx == 0) return null;
    const scope = p.element(.scopes, procedure.root_scope_idx);
    const ranges = p.table(.scope_voff_data).sub(scope.voff_range_first, scope.voff_range_opl -| scope.voff_range_first);
    var taken: ?u64 = null;
    var i: u64 = 0;
    while (i + 1 < ranges.len) : (i += 2) {
        const min = base + ranges.get(i);
        const max = base + ranges.get(i + 1);
        if (max <= min or max - min > max_code) return null;
        const s = try memory.slice(c, arena, process, min, max, true, c.cache.nowUs() + 100_000);
        if (s.any_byte_bad or s.data.len != max - min) return null;
        const flow = try ctrl_flow.fromCode(arena, .{ .@"return" = true }, false, .x86, min, s.data);
        for (flow.exit_points) |x| {
            const n = takenBy(s.data[@intCast(x.vaddr - min)..]);
            if (taken) |t| if (t != n) return null;
            taken = n;
        }
    }
    return taken;
}

/// What the return `code` begins with takes: `ret n`, else none.
fn takenBy(code: []const u8) u64 {
    const at: usize = if (code[0] == 0xF2 or code[0] == 0xF3) 1 else 0;
    if (code.len < at + 3 or code[at] != 0xC2) return 0;
    return std.mem.readInt(u16, code[at + 1 ..][0..2], .little);
}

test "a value goes where a function returns one of its kind" {
    var r: RegBlock = .{ .rflags = 0x602, .fsw = 3 << 11, .ftw = 0xFF };
    clean(&r, .x86);
    try std.testing.expectEqual(0x202, r.rflags);
    try std.testing.expectEqual(0, r.ftw);
    putValue(&r, .x86, .integer_pair, 8, 0x1_0000_0002);
    try std.testing.expectEqual(2, r.rax);
    try std.testing.expectEqual(1, r.rdx);
    putValue(&r, .x86, .float_x87, 4, @as(u32, @bitCast(@as(f32, 2.5))));
    try std.testing.expectEqual(7 << 11, r.fsw);
    try std.testing.expectEqual(@TypeOf(r.st[0]){ .int1_frac63 = 0xA << 60, .sign1_exp15 = 0x4000 }, r.st[0]);
    putValue(&r, .x64, .float, 8, @bitCast(@as(f64, 0.25)));
    try std.testing.expectEqual(0.25, r.zmm[0].f64[0]);
}

test "what a 32-bit function takes off the stack is in its return" {
    try std.testing.expectEqual(8, takenBy(&.{ 0xC2, 8, 0 }));
    try std.testing.expectEqual(0, takenBy(&.{0xC3}));
    try std.testing.expectEqual(4, takenBy(&.{ 0xF3, 0xC2, 4, 0 }));
}
