//! What a register held as the selected frame's function began, for a
//! parameter whose register was used again (#617, #622): computed in the
//! caller's frame, by what the table of call sites in the caller's debug
//! information says of the call (`rstd.rdi.call_sites`). RIPTIDE's own;
//! the RAD Debugger's evaluator fails on such a value.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const effects = @import("../disasm/effects.zig");
const interpret_ = @import("interpret.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const entry = rstd.unwind.entry;
const call_sites = rstd.rdi.call_sites;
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

/// The register of RDI code `reg_code` as the function of the selected
/// frame (`c.interp.frames`) began, its low 8 bytes; null where nothing
/// says.
pub fn register(c: *Ctx, reg_code: u8) Allocator.Error!?u64 {
    const frames = c.interp.frames;
    if (frames.len < 2 or c.interp.entry_depth >= max_depth or c.interp.reg_arch != .x64) return null;
    const callee = try functionAt(c, frames[0]) orelse return null;
    // by a call in a tail's place it began again, with other values
    if (callee.restarts()) return null;
    const caller = try functionAt(c, frames[1]) orelse return null;
    if (!try called(c, caller, frames[1], callee.insts[0].addr)) return null;
    return fromTable(c, frames[1], reg_code);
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
fn fromTable(c: *Ctx, caller: Frame, reg_code: u8) Allocator.Error!?u64 {
    const module = moduleAt(c, caller.codeVaddr()) orelse return null;
    const rdi = c.dbgInfoFromModule(module).rdi;
    const table: call_sites.Table = .init(rdi);
    const loc = table.find(caller.ip_vaddr - module.vaddr_range.min, reg_code) orelse return null;
    if (rstd.rdi.location.kind(loc) != .val_bytecode_stream) return null;
    const saved = c.interp;
    defer c.interp = saved;
    c.interp = .{
        .primary_space = module.space,
        .reg_arch = saved.reg_arch,
        .reg_space = caller.reg_space,
        .module_base = module.vaddr_range.min,
        .cfa = caller.cfa,
        .frames = saved.frames[1..],
        .entry_depth = saved.entry_depth + 1,
    };
    const r = try interpret_.interpret(c, codeOf(rdi, loc));
    return if (r.code == .good) r.value.int else null;
}

/// Whether the call `caller` is in went to `start`. Where a function in
/// between made its last call a jump, what it was given is not what this
/// one was.
fn called(c: *Ctx, caller: *const entry.Function, frame: Frame, start: u64) Allocator.Error!bool {
    const n = caller.callBefore(frame.ip_vaddr) orelse return false;
    var to: u64 = switch (caller.insts[n].flow.call) {
        .addr => |x| x,
        .pointer => |x| readInt(c, x) orelse return false,
        .source => |s| sourceValue(c, frame, s) orelse return false,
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
            to = readInt(c, to +% 6 +% rel) orelse return false;
        } else return false;
    }
    return false;
}

/// A value from the registers of `frame` as unwinding gives them, which
/// are those that calls keep.
fn sourceValue(c: *Ctx, frame: Frame, source: entry.Source) ?u64 {
    switch (source) {
        .constant => |x| return x,
        .register => |r| {
            const v = keptRegister(c, frame, r.reg) orelse return null;
            return low(v +% @as(u64, @bitCast(r.off)), r.size);
        },
        .memory => |m| {
            const v = keptRegister(c, frame, m.base) orelse return null;
            var buf: [8]u8 = @splat(0);
            const size = @min(m.size, buf.len);
            const at = v +% @as(u64, @bitCast(m.off));
            if (!c.spaceRead(c.base.thread_process_space, buf[0..size], null, .{ .min = at, .max = at +% size })) return null;
            return std.mem.readInt(u64, &buf, .little);
        },
    }
}

fn low(v: u64, size: u8) u64 {
    return if (size >= 8) v else v & ((@as(u64, 1) << @intCast(size * 8)) - 1);
}

fn keptRegister(c: *Ctx, frame: Frame, reg: entry.Reg) ?u64 {
    if (entry.kept_regs & entry.bit(reg) == 0) return null;
    var buf: [8]u8 = undefined;
    if (!interpret_.readRegister(c, frame.reg_space, rdiCode(reg), 0, &buf)) return null;
    return std.mem.readInt(u64, &buf, .little);
}

/// RDI's code of a general register, which it has in the order of their
/// numbers.
fn rdiCode(reg: entry.Reg) u8 {
    return rcx - 1 + @as(u8, reg);
}

fn readInt(c: *Ctx, vaddr: u64) ?u64 {
    var buf: [8]u8 = undefined;
    if (!c.spaceRead(c.base.thread_process_space, &buf, null, .{ .min = vaddr, .max = vaddr +% 8 })) return null;
    return std.mem.readInt(u64, &buf, .little);
}

fn moduleAt(c: *const Ctx, vaddr: u64) ?*const core.Module {
    for (c.base.modules) |*m| {
        if (m.vaddr_range.min <= vaddr and vaddr < m.vaddr_range.max and m.space.eql(c.base.thread_process_space)) return m;
    }
    return null;
}

/// The function of `frame`, decoded, by the ranges its debug information
/// gives it; null for one without, one too large, or one whose code is not
/// all there. Kept in `c` for the scope.
fn functionAt(c: *Ctx, frame: Frame) Allocator.Error!?*const entry.Function {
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
