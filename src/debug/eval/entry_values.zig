//! What a register held as the selected frame's function began, for a
//! parameter whose register was used again (#617, #622): computed in the
//! caller's frame, by what the table of call sites in the caller's debug
//! information says of the call (`rstd.rdi.call_sites`). Where that says
//! nothing, as for a PDB, it is inferred from the code of both functions
//! (#632; `rstd.unwind.entry`). RIPTIDE's own; the RAD Debugger's
//! evaluator fails on such a value.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const keys = @import("types/keys.zig");
const effects = @import("../disasm/effects.zig");
const interpret_ = @import("interpret.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const entry = rstd.unwind.entry;
const call_sites = rstd.rdi.call_sites;
const location = rstd.rdi.location;
const encodeRegReadParam = rstd.rdi.eval.encodeRegReadParam;
const rcx = @backingInt(rstd.rdi.regs.RegCodeX64.rcx);

/// A frame of the thread's stack: the selected one, then those it was
/// called from, without the inlined ones.
pub const Frame = struct {
    ip_vaddr: u64,
    /// It called the frame below it: `ip_vaddr` is after the call.
    in_call: bool,
    cfa: u64 = 0,
    reg_space: core.Space,

    /// An address in its function.
    fn codeVaddr(f: Frame) u64 {
        return if (f.in_call) f.ip_vaddr -| 1 else f.ip_vaddr;
    }
};

/// A caller may only pass on what it was given: followed this far.
const max_depth = 16;

/// Larger functions are not decoded.
const max_code = 1 << 16;

/// Larger function tables are not read.
const max_pdata = 1 << 22;

pub const Held = struct {
    /// The low 8 bytes.
    value: u64,
    /// From the code, not from what the debug information says.
    inferred: bool = false,
};

/// The register of RDI code `reg_code` as the function of the selected
/// frame (`c.interp.frames`) began; null where nothing says.
pub fn register(c: *Ctx, reg_code: u8) Allocator.Error!?Held {
    const frames = c.interp.frames;
    if (frames.len == 0 or c.interp.entry_depth >= max_depth or c.interp.reg_arch != .x64) return null;
    const callee = try functionAt(c, frames[0]) orelse return null;
    // by a call in a tail's place it began again, with other values
    if (callee.restarts()) return null;
    const caller = try callerOf(c, callee);
    if (caller != null) if (try fromTable(c, frames[1], reg_code)) |h| return h;
    if (!c.interp.infer) return null;
    const reg = parameterReg(reg_code) orelse return null;
    if (entry.home(callee, frames[0].ip_vaddr, reg)) |h| {
        const v = readInt(c, frames[0].cfa +% @as(u64, @bitCast(h.off)), h.size) orelse return null;
        return .{ .value = v, .inferred = true };
    }
    const f = caller orelse return null;
    if (try mayResume(c, frames[1])) return null;
    const v = try sourceValue(c, frames[1], entry.argument(f, frames[1].ip_vaddr, reg) orelse return null) orelse return null;
    return .{ .value = v, .inferred = true };
}

/// The function of the next frame, where its call is of `callee`.
fn callerOf(c: *Ctx, callee: *const entry.Function) Allocator.Error!?*const entry.Function {
    const frames = c.interp.frames;
    if (frames.len < 2) return null;
    const caller = try functionAt(c, frames[1]) orelse return null;
    return if (try called(c, caller, frames[1], callee.insts[0].addr)) caller else null;
}

/// The register of a parameter of RDI code `reg_code`.
fn parameterReg(reg_code: u8) ?entry.Reg {
    const reg = std.math.cast(entry.Reg, @as(i16, reg_code) - rdiCode(0)) orelse return null;
    return switch (reg) {
        1, 2, 8, 9 => reg,
        else => null,
    };
}

/// What computes `local`, a parameter `rdi` has no place for here: the
/// value it had as the function began, where the function's code is seen to
/// have kept it for as long as it was somewhere. Null where it is not, or
/// that value is not known.
pub fn keptParameter(c: *Ctx, rdi: *const rstd.rdi.Parsed, local: *const rstd.rdi.format.Symbol) Allocator.Error!?[]const u8 {
    const frames = c.interp.frames;
    if (!c.interp.infer or frames.len == 0 or local.symbol_flags & rstd.rdi.format.SymbolFlags.is_param == 0) return null;
    // with a table of calls, a parameter that was not changed says so
    if (call_sites.Table.init(rdi).sites.len != 0) return null;
    const f = try functionAt(c, frames[0]) orelse return null;
    const base = c.base.primary_module.vaddr_range.min;
    var places: std.ArrayList(entry.Place) = .empty;
    defer places.deinit(c.gpa);
    var given: ?u8 = null;
    for (0..@intCast(location.setCount(local.location))) |i| {
        const x = rdi.element(.locations_set_elements, location.setFirstIndex(local.location) + i);
        const code: ?u8 = if (location.kind(x.location) == .val_reg) location.regCode(x.location) else null;
        try places.append(c.gpa, .{ .min = base + x.voff_first, .max = base + x.voff_opl, .reg = if (code) |r| generalReg(r) else null });
        if (base + x.voff_first <= f.insts[0].addr and f.insts[0].addr < base + x.voff_opl) given = code;
    }
    const reg_code = given orelse return null;
    if (!entry.isKept(f, places.items)) return null;
    const param = std.mem.toBytes(std.mem.nativeToLittle(u32, encodeRegReadParam(reg_code, 8, 0)));
    const read = [_]u8{@backingInt(core.EvalOp.reg_read)} ++ param;
    const code = [_]u8{ @backingInt(core.EvalOp.call_site_value), read.len, 0, 0, 0 } ++ read;
    return if ((try interpret_.interpret(c, &code)).code == .good) try c.arena().dupe(u8, &code) else null;
}

/// Whether `loc` of `rdi` is of what a register held as the function
/// began, and that is not known.
pub fn isUnknown(c: *Ctx, rdi: *const rstd.rdi.Parsed, loc: rstd.rdi.location.Location) Allocator.Error!bool {
    if (rstd.rdi.location.kind(loc) != .val_bytecode_stream and rstd.rdi.location.kind(loc) != .addr_bytecode_stream) return false;
    const code = codeOf(rdi, loc);
    var off: usize = 0;
    while (off < code.len) {
        const op: core.EvalOp = @fromBackingInt(code[off]);
        if (op == .stop) return false;
        if (op == .call_site_value) return (try interpret_.interpret(c, code)).code != .good;
        off += 1 + op.info().decodes;
    }
    return false;
}

fn codeOf(rdi: *const rstd.rdi.Parsed, loc: rstd.rdi.location.Location) []const u8 {
    const all = rdi.table(.locations_bytecode_data).data;
    return all[@intCast(@min(rstd.rdi.location.bytecodeDataOff(loc), all.len))..];
}

/// What the table of the caller's debug information says of the call
/// `caller` is in.
fn fromTable(c: *Ctx, caller: Frame, reg_code: u8) Allocator.Error!?Held {
    const module = moduleAt(c, caller.codeVaddr()) orelse return null;
    const rdi = c.dbgInfoFromModule(module).rdi;
    const table: call_sites.Table = .init(rdi);
    const loc = table.find(caller.ip_vaddr - module.vaddr_range.min, reg_code) orelse return null;
    if (rstd.rdi.location.kind(loc) != .val_bytecode_stream) return null;
    const saved = c.interp;
    defer c.interp = saved;
    c.interp = inCaller(saved, module);
    const r = try interpret_.interpretNumber(c, codeOf(rdi, loc));
    return if (r.code == .good) .{ .value = r.value.int, .inferred = r.inferred } else null;
}

/// `ctx` for its next frame, which is in `module`.
fn inCaller(ctx: interpret_.InterpretCtx, module: *const core.Module) interpret_.InterpretCtx {
    const caller = ctx.frames[1];
    return .{
        .primary_space = module.space,
        .reg_arch = ctx.reg_arch,
        .reg_space = caller.reg_space,
        .module_base = module.vaddr_range.min,
        .cfa = caller.cfa,
        .frames = ctx.frames[1..],
        .entry_depth = ctx.entry_depth + 1,
        .infer = ctx.infer,
    };
}

/// Whether the call `caller` is in went to `start`. Where a function in
/// between made its last call a jump, what it was given is not what this
/// one was.
fn called(c: *Ctx, caller: *const entry.Function, frame: Frame, start: u64) Allocator.Error!bool {
    const n = caller.callBefore(frame.ip_vaddr) orelse return false;
    var to: u64 = switch (caller.insts[n].flow.call) {
        .addr => |x| x,
        .pointer => |x| readInt(c, x, 8) orelse return false,
        .source => |s| blk: {
            // a register that calls do not keep: what made it
            const made = if (s == .register and s.register.off == 0 and entry.kept_regs & entry.bit(s.register.reg) == 0)
                entry.argument(caller, frame.ip_vaddr, s.register.reg) orelse return false
            else
                s;
            break :blk try sourceValue(c, frame, made) orelse return false;
        },
        .unknown => return false,
    };
    // through an import's jump, or a linker's
    for (0..3) |_| {
        if (to == start) return true;
        var code: [6]u8 = undefined;
        if (!c.spaceRead(c.base.thread_process_space, &code, null, .{ .min = to, .max = to +% code.len })) return false;
        const rel: u64 = @bitCast(@as(i64, std.mem.readInt(i32, code[if (code[0] == 0xE9) 1 else 2..][0..4], .little)));
        if (code[0] == 0xE9) {
            to = to +% 5 +% rel;
        } else if (code[0] == 0xFF and code[1] == 0x25) {
            to = readInt(c, to +% 6 +% rel, 8) orelse return false;
        } else return false;
    }
    return false;
}

/// A value from the registers of `frame`, the next one, as unwinding gives
/// them, which are those that calls keep.
fn sourceValue(c: *Ctx, frame: Frame, source: entry.Source) Allocator.Error!?u64 {
    switch (source) {
        .constant => |x| return x,
        .register => |r| {
            const v = keptRegister(c, frame, r.reg) orelse return null;
            return low(v +% @as(u64, @bitCast(r.off)), r.size);
        },
        .memory => |m| {
            const v = keptRegister(c, frame, m.base) orelse return null;
            return readInt(c, v +% @as(u64, @bitCast(m.off)), m.size);
        },
        .given => |r| {
            const module = moduleAt(c, frame.codeVaddr()) orelse return null;
            const saved = c.interp;
            defer c.interp = saved;
            c.interp = inCaller(saved, module);
            const h = try register(c, rdiCode(r.reg)) orelse return null;
            return low(h.value +% @as(u64, @bitCast(r.off)), r.size);
        },
    }
}

fn low(v: u64, size: u8) u64 {
    return if (size >= 8) v else v & ((@as(u64, 1) << @intCast(size * 8)) - 1);
}

/// Whether a caller's register of RDI code `reg_code` is as it was at its
/// call: the general ones that calls keep.
pub fn isKeptRegister(reg_code: u8) bool {
    return entry.kept_regs & entry.bit(generalReg(reg_code) orelse return false) != 0;
}

fn keptRegister(c: *Ctx, frame: Frame, reg: entry.Reg) ?u64 {
    if (entry.kept_regs & entry.bit(reg) == 0) return null;
    var buf: [8]u8 = undefined;
    if (!interpret_.readRegister(c, frame.reg_space, rdiCode(reg), 0, &buf)) return null;
    return std.mem.readInt(u64, &buf, .little);
}

/// The general register of RDI code `reg_code`.
fn generalReg(reg_code: u8) ?entry.Reg {
    return std.math.cast(entry.Reg, @as(i16, reg_code) - rdiCode(0));
}

/// RDI's code of a general register, which it has in the order of their
/// numbers.
pub fn rdiCode(reg: entry.Reg) u8 {
    return rcx - 1 + @as(u8, reg);
}

/// `size` bytes at `vaddr`, at most 8, the rest zero.
fn readInt(c: *Ctx, vaddr: u64, size: u8) ?u64 {
    var buf: [8]u8 = @splat(0);
    const n = @min(size, buf.len);
    if (!c.spaceRead(c.base.thread_process_space, buf[0..n], null, .{ .min = vaddr, .max = vaddr +% n })) return null;
    return std.mem.readInt(u64, &buf, .little);
}

fn moduleAt(c: *const Ctx, vaddr: u64) ?*const core.Module {
    for (c.base.modules) |*m| {
        if (m.vaddr_range.min <= vaddr and vaddr < m.vaddr_range.max and m.space.eql(c.base.thread_process_space)) return m;
    }
    return null;
}

/// Whether the function of `frame` may go on in the middle after an
/// exception, which its jumps do not show: its unwind information names a
/// handler, or is a part of another function's.
fn mayResume(c: *Ctx, frame: Frame) Allocator.Error!bool {
    const module = moduleAt(c, frame.codeVaddr()) orelse return true;
    const base = module.vaddr_range.min;
    const got = try c.unwind_tables.getOrPut(c.arena(), base);
    if (!got.found_existing) got.value_ptr.* = try pdataOf(c, module);
    const pdata = got.value_ptr.* orelse return true;
    // a function without an entry calls nothing
    const e = rstd.unwind.pe_x64.pdataFromVoff(pdata, frame.codeVaddr() - base) orelse return true;
    const info = readInt(c, base + e.voff_unwind_info, 1) orelse return true;
    const flags = rstd.pe.unwind_codes.UnwindInfoFlag;
    // the version is in the low 3 bits; the handler of cleanups alone does
    // not go on in the function
    return info >> 3 & (flags.ehandler | flags.chained) != 0;
}

/// The function table of `module` from its memory.
fn pdataOf(c: *Ctx, module: *const core.Module) Allocator.Error!?[]const u8 {
    const rdi = c.dbgInfoFromModule(module).rdi;
    const sections = rdi.table(.binary_sections);
    for (0..@intCast(sections.len)) |i| {
        const s = sections.get(i);
        if (!std.mem.eql(u8, rdi.stringFromIdx(s.name_string_idx), ".pdata")) continue;
        if (s.voff_opl <= s.voff_first or s.voff_opl - s.voff_first > max_pdata) return null;
        const out = try c.arena().alloc(u8, @intCast(s.voff_opl - s.voff_first));
        const base = module.vaddr_range.min;
        return if (c.spaceRead(module.space, out, null, .{ .min = base + s.voff_first, .max = base + s.voff_opl })) out else null;
    }
    return null;
}

/// The function of `frame`, decoded, by the ranges its debug information
/// gives it; null for one without, one too large, or one whose code is not
/// all there. Kept in `c` for the scope.
pub fn functionAt(c: *Ctx, frame: Frame) Allocator.Error!?*const entry.Function {
    const vaddr = frame.codeVaddr();
    const module = moduleAt(c, vaddr) orelse return null;
    const base = module.vaddr_range.min;
    const rdi = c.dbgInfoFromModule(module).rdi;
    const proc = rdi.procedureFromVoff(vaddr - base);
    if (proc.root_scope_idx == 0) return null;
    const scope = rdi.element(.scopes, proc.root_scope_idx);
    const ranges = rdi.table(.scope_voff_data).sub(scope.voff_range_first, scope.voff_range_opl -| scope.voff_range_first);
    const start = base + ranges.get(0);
    if (c.functions.get(start)) |f| return f;

    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    var insts: std.ArrayList(entry.Inst) = .empty;
    var total: u64 = 0;
    var i: u64 = 0;
    while (i + 1 < ranges.len) : (i += 2) {
        const range: core.Range = .{ .min = base + ranges.get(i), .max = base + ranges.get(i + 1) };
        total += range.len();
        if (total > max_code) return null;
        const code = try scratch.allocator().alloc(u8, @intCast(range.len()));
        if (!c.spaceRead(module.space, code, null, range)) return null;
        if (!try effects.decode(scratch.allocator(), &insts, range.min, code)) return null;
    }
    std.mem.sort(entry.Inst, insts.items, {}, struct {
        fn f(_: void, a: entry.Inst, b: entry.Inst) bool {
            return a.addr < b.addr;
        }
    }.f);
    // one that begins in the middle of its code is not followed
    if (insts.items.len == 0 or insts.items[0].addr != start) return null;
    const f = try c.arena().create(entry.Function);
    f.* = try .init(c.arena(), try c.arena().dupe(entry.Inst, insts.items));
    try c.functions.put(c.arena(), start, f);
    return f;
}
