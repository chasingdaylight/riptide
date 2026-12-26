//! A function's instructions as what they do to registers, the stack and
//! memory, for `rstd.unwind.entry`, which finds in them what a function's
//! registers held as it began (#622, #632). RIPTIDE's own, over Zydis.

const std = @import("std");
const rstd = @import("rstd");
const c = @import("zydis");

const Allocator = std.mem.Allocator;
const entry = rstd.unwind.entry;
const Inst = entry.Inst;
const Reg = entry.Reg;

const mode = c.ZYDIS_MACHINE_MODE_LONG_64;

/// The instructions of `code`, which is at `vaddr`, added to `out`; false
/// where some of it does not decode.
pub fn decode(a: Allocator, out: *std.ArrayList(Inst), vaddr: u64, code: []const u8) Allocator.Error!bool {
    var decoder: c.ZydisDecoder = undefined;
    if (failed(c.ZydisDecoderInit(&decoder, mode, c.ZYDIS_STACK_WIDTH_64))) return false;
    var off: usize = 0;
    while (off < code.len) {
        var z: c.ZydisDecodedInstruction = undefined;
        var ops_buf: [c.ZYDIS_MAX_OPERAND_COUNT]c.ZydisDecodedOperand = undefined;
        if (failed(c.ZydisDecoderDecodeFull(&decoder, code[off..].ptr, code.len - off, &z, &ops_buf))) return false;
        try out.append(a, effects(&z, ops_buf[0..z.operand_count], vaddr + off));
        off += z.length;
    }
    return true;
}

fn failed(status: c.ZyanStatus) bool {
    return status & 0x80000000 != 0;
}

/// The general register that is or holds `r`.
fn gpr(r: c.ZydisRegister) ?Reg {
    const whole = c.ZydisRegisterGetLargestEnclosing(mode, r);
    if (c.ZydisRegisterGetClass(whole) != c.ZYDIS_REGCLASS_GPR64) return null;
    return std.math.cast(Reg, c.ZydisRegisterGetId(whole));
}

/// The register of an operand that is all of one, or its low four bytes,
/// a write of which clears the rest.
fn wide(op: *const c.ZydisDecodedOperand) ?Reg {
    if (op.type != c.ZYDIS_OPERAND_TYPE_REGISTER or (op.size != 64 and op.size != 32)) return null;
    return gpr(op.unnamed_0.reg.value);
}

/// The memory of an operand at a register and an offset alone.
fn slotOf(op: *const c.ZydisDecodedOperand) ?entry.Slot {
    const m = &op.unnamed_0.mem;
    if (m.index != c.ZYDIS_REGISTER_NONE or m.segment == c.ZYDIS_REGISTER_FS or m.segment == c.ZYDIS_REGISTER_GS) return null;
    if (c.ZydisRegisterGetClass(m.base) != c.ZYDIS_REGCLASS_GPR64) return null;
    const size = op.size / 8;
    if (size > 64) return null;
    return .{ .base = gpr(m.base) orelse return null, .off = m.disp.value, .size = @intCast(size) };
}

fn effects(z: *const c.ZydisDecodedInstruction, ops: []const c.ZydisDecodedOperand, addr: u64) Inst {
    var i: Inst = .{ .addr = addr, .size = z.length };
    for (ops) |*op| {
        if (op.actions & c.ZYDIS_OPERAND_ACTION_MASK_WRITE == 0) continue;
        if (op.type == c.ZYDIS_OPERAND_TYPE_REGISTER) {
            if (gpr(op.unnamed_0.reg.value)) |r| i.writes |= entry.bit(r);
        } else if (op.type == c.ZYDIS_OPERAND_TYPE_MEMORY) {
            i.writes_memory = true;
            const repeats = c.ZYDIS_ATTRIB_HAS_REP | c.ZYDIS_ATTRIB_HAS_REPE | c.ZYDIS_ATTRIB_HAS_REPNE;
            // one of two places written, or of many, is not known
            i.store = if (i.store == null and z.attributes & repeats == 0) if (slotOf(op)) |s| .{ .slot = s } else null else null;
        }
    }
    const visible = ops[0..z.operand_count_visible];
    if (visible.len == 2) moves(z, &visible[0], &visible[1], &i);
    if (i.writes & entry.bit(entry.rsp) != 0) i.sp_delta = stackDelta(z, visible, &i);
    i.flow = flowOf(z, visible, &i);
    if (i.flow == .call) {
        i.writes = entry.volatile_regs;
        i.sp_delta = 0;
    }
    // where a return leaves the stack pointer is not the function's
    if (i.flow == .leave) i.sp_delta = i.sp_delta orelse 0;
    return i;
}

/// What an instruction of two operands gives the first one.
fn moves(z: *const c.ZydisDecodedInstruction, dst: *const c.ZydisDecodedOperand, src: *const c.ZydisDecodedOperand, i: *Inst) void {
    switch (z.mnemonic) {
        c.ZYDIS_MNEMONIC_MOV => {
            if (dst.type == c.ZYDIS_OPERAND_TYPE_MEMORY) {
                if (i.store) |*s| s.reg = wide(src);
                return;
            }
            const reg = wide(dst) orelse return;
            const size: u8 = @intCast(dst.size / 8);
            // apart: an early return would leave half of `load`
            const source: entry.Source = switch (src.type) {
                c.ZYDIS_OPERAND_TYPE_IMMEDIATE => .{ .constant = narrow(src.unnamed_0.imm.value.u, size) },
                c.ZYDIS_OPERAND_TYPE_REGISTER => .{ .register = .{ .reg = wide(src) orelse return, .size = size } },
                c.ZYDIS_OPERAND_TYPE_MEMORY => .{ .memory = slotOf(src) orelse return },
                else => return,
            };
            i.load = .{ .reg = reg, .source = source };
        },
        c.ZYDIS_MNEMONIC_XOR, c.ZYDIS_MNEMONIC_SUB => {
            const reg = wide(dst) orelse return;
            if (src.type == c.ZYDIS_OPERAND_TYPE_REGISTER and src.unnamed_0.reg.value == dst.unnamed_0.reg.value) i.load = .{ .reg = reg, .source = .{ .constant = 0 } };
        },
        c.ZYDIS_MNEMONIC_LEA => {
            const m = &src.unnamed_0.mem;
            const reg = wide(dst) orelse {
                i.indexed_base = gpr(m.base);
                return;
            };
            const size: u8 = @intCast(dst.size / 8);
            if (absolute(z, src, i.addr)) |x| {
                i.load = .{ .reg = reg, .source = .{ .constant = narrow(x, size) } };
            } else if (gpr(m.base)) |base| {
                if (m.index == c.ZYDIS_REGISTER_NONE) {
                    i.load = .{ .reg = reg, .source = .{ .register = .{ .reg = base, .size = size, .off = m.disp.value } } };
                } else i.indexed_base = base;
            }
        },
        else => {},
    }
}

fn narrow(v: u64, size: u8) u64 {
    return if (size == 4) v & 0xFFFF_FFFF else v;
}

/// The address of an operand that is at one from the instruction's own.
fn absolute(z: *const c.ZydisDecodedInstruction, op: *const c.ZydisDecodedOperand, addr: u64) ?u64 {
    switch (op.type) {
        c.ZYDIS_OPERAND_TYPE_MEMORY => if (op.unnamed_0.mem.base != c.ZYDIS_REGISTER_RIP) return null,
        c.ZYDIS_OPERAND_TYPE_IMMEDIATE => {},
        else => return null,
    }
    var out: u64 = 0;
    return if (failed(c.ZydisCalcAbsoluteAddress(z, op, addr, &out))) null else out;
}

/// What an instruction that writes the stack pointer adds to it.
fn stackDelta(z: *const c.ZydisDecodedInstruction, visible: []const c.ZydisDecodedOperand, i: *const Inst) ?i64 {
    switch (z.mnemonic) {
        c.ZYDIS_MNEMONIC_PUSH, c.ZYDIS_MNEMONIC_PUSHFQ => return -@as(i64, z.operand_width / 8),
        c.ZYDIS_MNEMONIC_POP, c.ZYDIS_MNEMONIC_POPFQ => {
            // `pop rsp` leaves what was there
            const to_itself = visible.len == 1 and visible[0].type == c.ZYDIS_OPERAND_TYPE_REGISTER and gpr(visible[0].unnamed_0.reg.value) == entry.rsp;
            return if (to_itself) null else z.operand_width / 8;
        },
        c.ZYDIS_MNEMONIC_ADD, c.ZYDIS_MNEMONIC_SUB => {
            if (visible.len != 2 or visible[0].size != 64 or visible[1].type != c.ZYDIS_OPERAND_TYPE_IMMEDIATE) return null;
            const by = visible[1].unnamed_0.imm.value.s;
            return if (z.mnemonic == c.ZYDIS_MNEMONIC_ADD) by else -%by;
        },
        c.ZYDIS_MNEMONIC_LEA => {
            const l = i.load orelse return null;
            if (l.source != .register) return null;
            const r = l.source.register;
            return if (r.reg == entry.rsp and r.size == 8) r.off else null;
        },
        else => return null,
    }
}

fn flowOf(z: *const c.ZydisDecodedInstruction, visible: []const c.ZydisDecodedOperand, i: *const Inst) Inst.Flow {
    switch (z.meta.category) {
        c.ZYDIS_CATEGORY_CALL => return .{ .call = if (visible.len == 1) calleeOf(z, &visible[0], i.addr) else .unknown },
        c.ZYDIS_CATEGORY_RET => return .leave,
        c.ZYDIS_CATEGORY_COND_BR => return if (visible.len > 0) if (absolute(z, &visible[0], i.addr)) |t| .{ .branch = t } else .jump_unknown else .jump_unknown,
        c.ZYDIS_CATEGORY_UNCOND_BR => {
            if (visible.len != 1) return .jump_unknown;
            const to = absolute(z, &visible[0], i.addr) orelse return .jump_unknown;
            // through a pointer in the image: to another function
            return if (visible[0].type == c.ZYDIS_OPERAND_TYPE_MEMORY) .leave else .{ .jump = to };
        },
        else => {},
    }
    switch (z.mnemonic) {
        c.ZYDIS_MNEMONIC_INT3, c.ZYDIS_MNEMONIC_INT, c.ZYDIS_MNEMONIC_UD2, c.ZYDIS_MNEMONIC_HLT => return .leave,
        c.ZYDIS_MNEMONIC_LEA => if (visible.len == 2) if (absolute(z, &visible[1], i.addr)) |t| return .{ .code_address = t },
        else => {},
    }
    return .next;
}

fn calleeOf(z: *const c.ZydisDecodedInstruction, op: *const c.ZydisDecodedOperand, addr: u64) Inst.Callee {
    if (absolute(z, op, addr)) |t| return if (op.type == c.ZYDIS_OPERAND_TYPE_MEMORY) .{ .pointer = t } else .{ .addr = t };
    return switch (op.type) {
        c.ZYDIS_OPERAND_TYPE_REGISTER => .{ .source = .{ .register = .{ .reg = wide(op) orelse return .unknown } } },
        c.ZYDIS_OPERAND_TYPE_MEMORY => .{ .source = .{ .memory = slotOf(op) orelse return .unknown } },
        else => .unknown,
    };
}
