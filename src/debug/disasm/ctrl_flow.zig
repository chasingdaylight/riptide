//! The control-flow points of a range of code: the calls, jumps, returns
//! and changes to the stack pointer that stepping puts its traps at.
//! Ported from the RAD Debugger's `disasm/disasm.h` (`DASM_CtrlFlowPoint`,
//! `DASM_CtrlFlowInfo`) and `disasm/disasm.c`
//! (`dasm_ctrl_flow_info_from_arch_vaddr_code`) at d33d0a49 (MIT; Epic
//! Games Tools).
// cspell:ignore vaddr dasm

const std = @import("std");
const rstd = @import("rstd");
const inst_mod = @import("inst.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const InstFlags = inst_mod.InstFlags;

/// `DASM_CtrlFlowPoint`.
pub const Point = struct {
    vaddr: u64 = 0,
    jump_dest_vaddr: u64 = 0,
    inst_flags: InstFlags = .{},
};

/// `DASM_CtrlFlowInfo`; `exit_points` in the caller's allocator.
pub const Info = struct {
    exit_points: []Point = &.{},
    total_size: u64 = 0,
};

/// `dasm_ctrl_flow_info_from_arch_vaddr_code`: the instructions of `code`
/// at `vaddr` with any of `exit_points_mask`'s flags, and the last one
/// where `include_last_inst`. Decoding stops at bytes that do not decode.
pub fn fromCode(a: Allocator, exit_points_mask: InstFlags, include_last_inst: bool, arch: Arch, vaddr: u64, code: []const u8) Allocator.Error!Info {
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    var points: std.ArrayList(Point) = .empty;
    errdefer points.deinit(a);
    var total: u64 = 0;
    var offset: usize = 0;
    while (offset < code.len) {
        _ = scratch.reset(.retain_capacity);
        const inst = try inst_mod.fromCode(scratch.allocator(), arch, vaddr +% offset, code[offset..], .intel);
        // where the reference would loop on bytes that do not decode
        if (inst.size == 0) break;
        const inst_vaddr = vaddr +% offset;
        offset += inst.size;
        total += inst.size;
        if (inst.flags.any(exit_points_mask) or (include_last_inst and offset >= code.len)) {
            try points.append(a, .{ .vaddr = inst_vaddr, .jump_dest_vaddr = inst.dst_vaddr, .inst_flags = inst.flags });
        }
    }
    return .{ .exit_points = try points.toOwnedSlice(a), .total_size = total };
}
