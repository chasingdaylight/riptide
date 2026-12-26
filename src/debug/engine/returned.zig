//! What a function returned, once Step Out has left it (#866): where the
//! calling conventions of Windows leave a value of the type its debug
//! information says. Where that is not sure, there is none. RIPTIDE's own;
//! the RAD Debugger shows no such value.
//!
//! No value: a small structure of C++ (its members and functions say how it
//! is returned, which is not kept here) or in 32 bits, a structure of
//! Zig's or another language's, whose convention is their compilers' own,
//! vectors, complex numbers and 128-bit integers. An optimizer may leave
//! the result of a function whose callers it all knows unset where none of
//! them needs it: of such a function, a value only where the caller reads
//! it next.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");
const memory = @import("memory.zig");
const uses = @import("../disasm/uses.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const Handle = types.Handle;
const RegBlock = rstd.arch.x64.RegBlock;
const rdi = rstd.rdi;

/// How a value is returned.
pub const How = enum {
    /// In `rax` or `eax`.
    integer,
    /// In `edx` and `eax`.
    integer_pair,
    /// In `xmm0`.
    float,
    /// In `st0`.
    float_x87,
    /// In memory the caller gave, whose address is in `rax` or `eax`.
    object,
};

/// A function's result.
pub const Result = struct {
    /// The type, in the module's debug information.
    type_idx: u32,
    /// Its size.
    size: u32,
    how: How,
    /// The compiler may know every caller.
    is_local: bool,
};

/// What is to be returned, known before the step.
pub const Expected = struct {
    thread: Handle,
    process: Handle,
    arch: Arch,
    /// The module of the function.
    module_base: u64,
    result: Result,
    /// The caller's instruction after the call, and its stack pointer.
    ip: u64,
    sp: u64,
};

pub const Place = union(enum) {
    /// An offset into the thread's register block, for what is over 8 bytes.
    register: u64,
    memory: u64,
    value: u64,
};

pub const Returned = struct {
    thread: Handle,
    module_base: u64,
    type_idx: u32,
    place: Place,
};

/// The type that the function at `voff` returns, and how.
pub fn resultOf(p: *const rdi.Parsed, arch: Arch, voff: u64) ?Result {
    const procedure = p.procedureFromVoff(voff);
    const function = p.element(.type_nodes, procedure.type_idx);
    if (function.kind != .function and function.kind != .method) return null;
    const type_idx = function.directTypeIdx();
    const unit = p.unitFromVoff(voff);
    var node = p.element(.type_nodes, type_idx);
    for (0..16) |_| {
        if (node.kind != .modifier and node.kind != .alias) break;
        node = p.element(.type_nodes, node.directTypeIdx());
    }
    return .{
        .type_idx = type_idx,
        .how = howOf(p, arch, &node, &unit) orelse return null,
        .size = node.byte_size,
        .is_local = procedure.container_flags & rdi.format.ContainerFlags.external == 0 or isZig(p, &unit),
    };
}

pub fn isZig(p: *const rdi.Parsed, unit: *const rdi.format.Unit) bool {
    return std.mem.find(u8, p.stringFromIdx(unit.compiler_name_string_idx), "zig") != null;
}

fn howOf(p: *const rdi.Parsed, arch: Arch, node: *const rdi.types.TypeNode, unit: *const rdi.format.Unit) ?How {
    const word: u32 = switch (arch) {
        .x64 => 8,
        .x86 => 4,
        else => return null,
    };
    switch (node.kind) {
        .handle, .hresult, .char8, .char16, .char32, .uchar8, .uchar16, .uchar32, .u8, .u16, .u32, .u64, .s8, .s16, .s32, .s64, .bool, .ptr, .lref, .rref, .@"enum" => {
            if (node.byte_size == 0) return null;
            return if (node.byte_size <= word) .integer else if (node.byte_size == 8) .integer_pair else null;
        },
        .f32, .f64 => return if (arch == .x64) .float else .float_x87,
        .f80 => return if (arch == .x64) null else .float_x87,
        .@"struct", .class, .@"union" => {
            if (node.byte_size == 0) return null;
            if (unit.language != .c and unit.language != .cplusplus) return null;
            if (isZig(p, unit)) return null;
            switch (node.byte_size) {
                1, 2, 4, 8 => return if (arch == .x64 and unit.language == .c) .integer else null,
                else => return .object,
            }
        },
        else => return null,
    }
}

/// The value, where `e.thread` stopped with `regs` as its function
/// returned; null where it has not, or it may have left none.
pub fn at(c: *Ctrl, arena: Allocator, e: *const Expected, regs: *const RegBlock) Allocator.Error!?Returned {
    if (regs.rip != e.ip) return null;
    // a 32-bit function may take its parameters off the stack
    const taken = regs.rsp -% e.sp;
    if (taken > @as(u64, if (e.arch == .x86) 1024 else 0)) return null;
    if (e.result.is_local and e.result.how != .float_x87 and !try isRead(c, arena, e)) return null;
    const info = rstd.arch.infoFromArch(e.arch);
    const place: Place = switch (e.result.how) {
        .integer => .{ .value = low(regs.rax, e.result.size) },
        .integer_pair => .{ .value = regs.rdx << 32 | (regs.rax & 0xffff_ffff) },
        .float => .{ .value = low(std.mem.readInt(u64, regs.constBytes()[offsetOf(info, "xmm0")..][0..8], .little), e.result.size) },
        .float_x87 => blk: {
            // an optimizer returns one in `xmm0` where it knows every caller
            const top: u3 = @truncate(regs.fsw >> 11);
            if (regs.ftw >> top & 1 == 0) return null;
            const off = offsetOf(info, "st0");
            const v: f80 = @bitCast(std.mem.readInt(u80, regs.constBytes()[off..][0..10], .little));
            break :blk switch (e.result.size) {
                4 => .{ .value = @as(u32, @bitCast(@as(f32, @floatCast(v)))) },
                8 => .{ .value = @bitCast(@as(f64, @floatCast(v))) },
                else => .{ .register = off },
            };
        },
        .object => .{ .memory = if (e.arch == .x86) regs.rax & 0xffff_ffff else regs.rax },
    };
    return .{
        .thread = e.thread,
        .module_base = e.module_base,
        .type_idx = e.result.type_idx,
        .place = place,
    };
}

/// The low `size` bytes of `v`.
fn low(v: u64, size: u32) u64 {
    return if (size >= 8) v else v & (@as(u64, 1) << @intCast(size * 8)) - 1;
}

fn offsetOf(info: *const rstd.arch.Info, name: []const u8) u16 {
    return info.ranges[rstd.arch.regCodeFromName(info, name)].min;
}

/// Whether the caller reads the result next.
fn isRead(c: *Ctrl, arena: Allocator, e: *const Expected) Allocator.Error!bool {
    const s = try memory.slice(c, arena, e.process, e.ip, e.ip + 64, true, c.cache.nowUs() + 10_000);
    if (s.any_byte_bad) return false;
    return uses.readsResult(e.arch, s.data, if (e.result.how == .float) .float else .integer);
}
