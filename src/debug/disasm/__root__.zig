//! The disassembler: x64 instructions decoded by Zydis (#230), their
//! control-flow points, which stepping traps, and the text of a range of
//! code with its source lines, which the Disassembly view shows. Ported
//! from the RAD Debugger's `disasm` and `x64/disasm` at d33d0a49 (MIT;
//! Epic Games Tools). It is RIPTIDE's, not rstd's, as it is built on
//! RIPTIDE's dependency, Zydis.

const inst = @import("inst.zig");

pub const ctrl_flow = @import("ctrl_flow.zig");
pub const effects = @import("effects.zig");
pub const text = @import("text.zig");
pub const regs = @import("regs.zig");
pub const uses = @import("uses.zig");
pub const Cache = @import("Cache.zig");

pub const Syntax = inst.Syntax;
pub const InstFlags = inst.InstFlags;
pub const Inst = inst.Inst;
pub const fromCode = inst.fromCode;
pub const maxInstructionSize = inst.maxInstructionSize;

test {
    _ = inst;
    _ = ctrl_flow;
    _ = effects;
    _ = text;
    _ = regs;
    _ = Cache;
    _ = @import("_test/effects.zig");
    _ = @import("_test/inst.zig");
    _ = @import("_test/program.zig");
    _ = @import("_test/uses.zig");
}
