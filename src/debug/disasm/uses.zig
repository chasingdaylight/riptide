//! Whether code after a call uses what the call returned (#866).
//! RIPTIDE's own, over Zydis.

// cspell:ignore XORPS XORPD PXOR VXORPS VXORPD VPXOR

const rstd = @import("rstd");
const c = @import("zydis");

/// The register a function returns a value in: `rax` or `eax`, or `xmm0`.
pub const Result = enum { integer, float };

/// The most instructions looked at.
const max_instructions = 12;

/// Whether `code` reads the register before anything writes it, up to the
/// next call, jump or return: then it holds what the call returned.
pub fn readsResult(arch: rstd.arch.Arch, code: []const u8, result: Result) bool {
    const mode: c.ZydisMachineMode, const width: c.ZydisStackWidth = switch (arch) {
        .x64 => .{ c.ZYDIS_MACHINE_MODE_LONG_64, c.ZYDIS_STACK_WIDTH_64 },
        .x86 => .{ c.ZYDIS_MACHINE_MODE_LEGACY_32, c.ZYDIS_STACK_WIDTH_32 },
        else => return false,
    };
    var decoder: c.ZydisDecoder = undefined;
    if (failed(c.ZydisDecoderInit(&decoder, mode, width))) return false;
    const reg = c.ZydisRegisterGetLargestEnclosing(mode, switch (result) {
        .integer => c.ZYDIS_REGISTER_EAX,
        .float => c.ZYDIS_REGISTER_XMM0,
    });
    var off: usize = 0;
    for (0..max_instructions) |_| {
        if (off >= code.len) return false;
        var z: c.ZydisDecodedInstruction = undefined;
        var ops: [c.ZYDIS_MAX_OPERAND_COUNT]c.ZydisDecodedOperand = undefined;
        if (failed(c.ZydisDecoderDecodeFull(&decoder, code[off..].ptr, code.len - off, &z, &ops))) return false;
        off += z.length;
        var reads = false;
        var writes = false;
        for (ops[0..z.operand_count]) |*op| switch (op.type) {
            c.ZYDIS_OPERAND_TYPE_REGISTER => if (c.ZydisRegisterGetLargestEnclosing(mode, op.unnamed_0.reg.value) == reg) {
                if (op.actions & c.ZYDIS_OPERAND_ACTION_MASK_READ != 0) reads = true;
                if (op.actions & c.ZYDIS_OPERAND_ACTION_MASK_WRITE != 0) writes = true;
            },
            c.ZYDIS_OPERAND_TYPE_MEMORY => for ([_]c.ZydisRegister{ op.unnamed_0.mem.base, op.unnamed_0.mem.index }) |r| {
                if (r != c.ZYDIS_REGISTER_NONE and c.ZydisRegisterGetLargestEnclosing(mode, r) == reg) reads = true;
            },
            else => {},
        };
        if (reads and !clears(ops[0..z.operand_count_visible], z.mnemonic)) return true;
        if (writes) return false;
        switch (z.meta.category) {
            c.ZYDIS_CATEGORY_CALL, c.ZYDIS_CATEGORY_RET, c.ZYDIS_CATEGORY_COND_BR, c.ZYDIS_CATEGORY_UNCOND_BR, c.ZYDIS_CATEGORY_INTERRUPT => return false,
            else => {},
        }
    }
    return false;
}

/// Whether an instruction makes a register zero with itself.
fn clears(visible: []const c.ZydisDecodedOperand, mnemonic: c.ZydisMnemonic) bool {
    switch (mnemonic) {
        c.ZYDIS_MNEMONIC_XOR, c.ZYDIS_MNEMONIC_SUB, c.ZYDIS_MNEMONIC_XORPS, c.ZYDIS_MNEMONIC_XORPD, c.ZYDIS_MNEMONIC_PXOR => {},
        c.ZYDIS_MNEMONIC_VXORPS, c.ZYDIS_MNEMONIC_VXORPD, c.ZYDIS_MNEMONIC_VPXOR => {},
        else => return false,
    }
    if (visible.len < 2) return false;
    const x = &visible[visible.len - 2];
    const y = &visible[visible.len - 1];
    return x.type == c.ZYDIS_OPERAND_TYPE_REGISTER and y.type == x.type and x.unnamed_0.reg.value == y.unnamed_0.reg.value;
}

fn failed(status: c.ZyanStatus) bool {
    return status & 0x80000000 != 0;
}
