//! One machine instruction decoded: its size, text, kind, the address it
//! jumps or calls to, and the registers it writes and reads. Ported from
//! the RAD Debugger's `disasm/disasm.h` (`DASM_Inst`, its flags and
//! syntaxes), `disasm/disasm.c` (`dasm_inst_from_code`) and
//! `x64/disasm/x64_disasm.c` (`x64_dasm_inst_from_code`) at d33d0a49
//! (MIT; Epic Games Tools), over Zydis (#230).

const std = @import("std");
const rstd = @import("rstd");
const c = @import("zydis");
const regs = @import("regs.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const RegCode = rstd.arch.RegCode;

/// `DASM_Syntax`.
pub const Syntax = enum { intel, att };

/// `DASM_InstFlags`.
pub const InstFlags = packed struct(u32) {
    call: bool = false,
    branch: bool = false,
    unconditional_jump: bool = false,
    @"return": bool = false,
    non_flow: bool = false,
    repeats: bool = false,
    changes_stack_pointer: bool = false,
    changes_stack_pointer_variably: bool = false,
    _: u24 = 0,

    pub fn bits(f: InstFlags) u32 {
        return @bitCast(f);
    }

    /// Whether `f` has any of `mask`'s flags.
    pub fn any(f: InstFlags, mask: InstFlags) bool {
        return f.bits() & mask.bits() != 0;
    }
};

/// `DASM_Inst`; `string` is in the caller's allocator.
pub const Inst = struct {
    flags: InstFlags = .{},
    size: u32 = 0,
    string: []const u8 = "",
    dst_vaddr: u64 = 0,
    dst_reg_code: RegCode = 0,
    dst_reg_off: i64 = 0,
    src_reg_code: RegCode = 0,
    src_reg_off: i64 = 0,
};

/// The bytes read for one instruction of `arch`; 64 for every arch, as
/// the reference's `max_instruction_size_from_arch` has it.
pub fn maxInstructionSize(arch: Arch) u64 {
    _ = arch;
    return 64;
}

/// `dasm_inst_from_code`: the instruction at the start of `code`, at
/// `vaddr`; size 0 where none decodes, or for another arch than x64 and,
/// which the reference has none for, x86.
pub fn fromCode(a: Allocator, arch: Arch, vaddr: u64, code: []const u8, syntax: Syntax) Allocator.Error!Inst {
    return switch (arch) {
        .x64 => x64FromCode(a, c.ZYDIS_MACHINE_MODE_LONG_64, vaddr, code, syntax),
        .x86 => x64FromCode(a, c.ZYDIS_MACHINE_MODE_LEGACY_32, vaddr, code, syntax),
        else => .{},
    };
}

/// `x64_dasm_inst_from_code`, in 32-bit mode too.
fn x64FromCode(a: Allocator, mode: c.ZydisMachineMode, vaddr: u64, code: []const u8, syntax: Syntax) Allocator.Error!Inst {
    var z: c.ZydisDisassembledInstruction = std.mem.zeroes(c.ZydisDisassembledInstruction);
    const status = switch (syntax) {
        .intel => c.ZydisDisassembleIntel(mode, vaddr, code.ptr, code.len, &z),
        .att => c.ZydisDisassembleATT(mode, vaddr, code.ptr, code.len, &z),
    };
    // a failure may leave a partial length behind: size 0, no text
    if (status & 0x80000000 != 0) return .{};

    var flags: InstFlags = .{};
    var dst_vaddr: u64 = 0;
    var src_reg_code: RegCode = 0;
    var dst_reg_code: RegCode = 0;
    var src_reg_off: i64 = 0;
    var dst_reg_off: i64 = 0;

    const first_visible: ?*const c.ZydisDecodedOperand = if (z.info.operand_count_visible > 0) &z.operands[0] else null;
    const first: ?*const c.ZydisDecodedOperand = if (z.info.operand_count > 0) &z.operands[0] else null;
    const second: ?*const c.ZydisDecodedOperand = if (z.info.operand_count > 1) &z.operands[1] else null;

    // the operands' registers, as the x64 layer's
    var x64_regs: [2]RegCode = .{ 0, 0 };
    for ([_]?*const c.ZydisDecodedOperand{ first, second }, &x64_regs) |op_or_null, *out| {
        const op = op_or_null orelse continue;
        const zreg: c.ZydisRegister = switch (op.type) {
            c.ZYDIS_OPERAND_TYPE_REGISTER => op.unnamed_0.reg.value,
            c.ZYDIS_OPERAND_TYPE_MEMORY => op.unnamed_0.mem.base,
            else => c.ZYDIS_REGISTER_NONE,
        };
        out.* = @backingInt(regs.fromZydis(zreg));
    }

    if (first) |op| if (op.actions & c.ZYDIS_OPERAND_ACTION_WRITE != 0) {
        dst_reg_code = x64_regs[0];
        if (op.type == c.ZYDIS_OPERAND_TYPE_MEMORY) dst_reg_off = op.unnamed_0.mem.disp.value;
    };
    // the reference takes the first operand's register here too
    if (second) |op| if (op.actions & c.ZYDIS_OPERAND_ACTION_READ != 0) {
        src_reg_code = x64_regs[0];
        if (op.type == c.ZYDIS_OPERAND_TYPE_MEMORY) src_reg_off = op.unnamed_0.mem.disp.value;
    };
    if (first_visible) |op| switch (op.encoding) {
        c.ZYDIS_OPERAND_ENCODING_JIMM8,
        c.ZYDIS_OPERAND_ENCODING_JIMM16,
        c.ZYDIS_OPERAND_ENCODING_JIMM32,
        c.ZYDIS_OPERAND_ENCODING_JIMM64,
        c.ZYDIS_OPERAND_ENCODING_JIMM16_32_64,
        c.ZYDIS_OPERAND_ENCODING_JIMM32_32_64,
        c.ZYDIS_OPERAND_ENCODING_JIMM16_32_32,
        => _ = c.ZydisCalcAbsoluteAddress(&z.info, op, vaddr, &dst_vaddr),
        else => {},
    };
    if (first) |op1| if (second) |op2| {
        if (op1.type == c.ZYDIS_OPERAND_TYPE_REGISTER) switch (op1.unnamed_0.reg.value) {
            c.ZYDIS_REGISTER_RSP, c.ZYDIS_REGISTER_ESP, c.ZYDIS_REGISTER_SP => {
                flags.changes_stack_pointer = true;
                if (op2.type != c.ZYDIS_OPERAND_TYPE_IMMEDIATE) flags.changes_stack_pointer_variably = true;
            },
            else => {},
        };
    };
    const rep_attribs = c.ZYDIS_ATTRIB_HAS_REP | c.ZYDIS_ATTRIB_HAS_REPE | c.ZYDIS_ATTRIB_HAS_REPZ | c.ZYDIS_ATTRIB_HAS_REPNZ | c.ZYDIS_ATTRIB_HAS_REPNE;
    if (z.info.attributes & rep_attribs != 0) flags.repeats = true;
    switch (z.info.mnemonic) {
        c.ZYDIS_MNEMONIC_CALL => flags.call = true,
        c.ZYDIS_MNEMONIC_JB,
        c.ZYDIS_MNEMONIC_JBE,
        c.ZYDIS_MNEMONIC_JCXZ,
        c.ZYDIS_MNEMONIC_JECXZ,
        c.ZYDIS_MNEMONIC_JKNZD,
        c.ZYDIS_MNEMONIC_JKZD,
        c.ZYDIS_MNEMONIC_JL,
        c.ZYDIS_MNEMONIC_JLE,
        c.ZYDIS_MNEMONIC_JNB,
        c.ZYDIS_MNEMONIC_JNBE,
        c.ZYDIS_MNEMONIC_JNL,
        c.ZYDIS_MNEMONIC_JNLE,
        c.ZYDIS_MNEMONIC_JNO,
        c.ZYDIS_MNEMONIC_JNP,
        c.ZYDIS_MNEMONIC_JNS,
        c.ZYDIS_MNEMONIC_JNZ,
        c.ZYDIS_MNEMONIC_JO,
        c.ZYDIS_MNEMONIC_JP,
        c.ZYDIS_MNEMONIC_JRCXZ,
        c.ZYDIS_MNEMONIC_JS,
        c.ZYDIS_MNEMONIC_JZ,
        c.ZYDIS_MNEMONIC_LOOP,
        c.ZYDIS_MNEMONIC_LOOPE,
        c.ZYDIS_MNEMONIC_LOOPNE,
        => flags.branch = true,
        c.ZYDIS_MNEMONIC_JMP => flags.unconditional_jump = true,
        c.ZYDIS_MNEMONIC_RET => flags.@"return" = true,
        c.ZYDIS_MNEMONIC_PUSH, c.ZYDIS_MNEMONIC_POP => flags.changes_stack_pointer = true,
        else => flags.non_flow = true,
    }

    const text = std.mem.sliceTo(&z.text, 0);
    return .{
        .flags = flags,
        .size = z.info.length,
        .string = try a.dupe(u8, text),
        .dst_vaddr = dst_vaddr,
        .dst_reg_code = dst_reg_code,
        .dst_reg_off = dst_reg_off,
        .src_reg_code = src_reg_code,
        .src_reg_off = src_reg_off,
    };
}
