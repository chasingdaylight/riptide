//! The registers a frame's function began with, for Restart Frame (#869):
//! its caller's, and the parameters', each read where the function keeps
//! it, if its code left that as it was given (`entry.isUnchanged`), or as
//! what its register was (`eval.entry_values`). x64 and what C and C++
//! compilers do; a parameter that is not sure is refused.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../debug/eval/__root__.zig");
const engine = @import("../../debug/engine/__root__.zig");

const Allocator = std.mem.Allocator;
const RegBlock = rstd.arch.x64.RegBlock;
const core = eval.core;
const entry = rstd.unwind.entry;
const entry_values = eval.entry_values;
const location = rstd.rdi.location;
const rdi = rstd.rdi;

/// The general registers of the first four, by their numbers.
const given_in = [_]entry.Reg{ 1, 2, 8, 9 };

/// Makes `regs`, the caller's as it called, those that the selected frame's
/// function began with; why it cannot, else null.
pub fn put(c: *eval.Ctx, a: Allocator, regs: *RegBlock) core.Error!?[]const u8 {
    if (c.interp.frames.len == 0) return "The selected frame is not known";
    const frame = c.interp.frames[0];
    const module = c.base.primary_module;
    const p = c.base.primary_dbg_info.rdi;
    const voff = c.base.thread_ip_voff;
    const procedure = p.procedureFromVoff(voff);
    if (procedure.root_scope_idx == 0) return "The function has no debug information, which its parameters are had from";
    const unit = p.unitFromVoff(voff);
    if ((unit.language != .c and unit.language != .cplusplus) or engine.returned.isZig(p, &unit)) return "Only functions of C and C++ are begun again";
    if (engine.returned.resultOf(p, .x64, voff)) |r| {
        if (r.how == .object) return "The function returns a structure in memory its caller gave, whose address is not known";
    } else if (!returnsNothing(p, &procedure)) return "How the function returns its value is not known";
    const f = try entry_values.functionAt(c, frame) orelse return "The function's code could not be read";
    if (f.insts.len == 0) return "The function's code could not be read";

    // the return address is still there
    const at = frame.cfa -% 8;
    if (readInt(c, at, 8) != regs.rip) return "The frame's return address is not where it was";

    const count = countOf(p, &procedure) orelse return "The function takes any number of parameters";
    const scope = p.element(.scopes, procedure.root_scope_idx);
    var n: usize = 0;
    var local_idx = scope.local_first;
    while (local_idx < scope.local_first +| scope.local_count) : (local_idx += 1) {
        const local = p.element(.local_variables, local_idx);
        if (local.symbol_flags & rdi.format.SymbolFlags.is_param == 0) continue;
        defer n += 1;
        const name = p.stringFromIdx(local.name_string_idx);
        const kind = kindOf(p, local.type_idx, unit.language) orelse return try a.print("The parameter {s} is of a type that is not put back", .{name});
        const size = kind.size;
        const loc = p.locationFromLocationVoff(local.location, voff);
        const kept: ?i64 = blk: {
            if (location.kind(loc) != .addr_bytecode_stream and location.kind(loc) != .addr_reg_plus_off) break :blk null;
            const oplist = try eval.ir.location.oplistFromLocation(a, p, loc);
            const r = try eval.interpret.interpretNumber(c, try eval.ir.lower.bytecodeFromOplist(a, &oplist));
            if (r.code != .good) break :blk null;
            const off: i64 = @bitCast(r.value.int -% frame.cfa);
            break :blk if (entry.isUnchanged(f, frame.ip_vaddr, off, size)) off else null;
        };
        // it still is on the stack
        if (n >= given_in.len) {
            if (kept == @as(i64, @intCast(8 * n))) continue;
            return try a.print("The parameter {s} may no longer be as it was given", .{name});
        }
        const value = blk: {
            if (kept) |off| if (readInt(c, frame.cfa +% @as(u64, @bitCast(off)), size)) |v| break :blk v;
            if (!kind.is_float) if (try entry_values.register(c, entry_values.rdiCode(given_in[n]))) |h| break :blk h.value;
            return try a.print("The parameter {s} may no longer be as it was given", .{name});
        };
        if (kind.is_float) {
            regs.zmm[n].u64[0] = value;
            regs.zmm[n].u64[1] = 0;
        } else switch (n) {
            0 => regs.rcx = value,
            1 => regs.rdx = value,
            2 => regs.r8 = value,
            else => regs.r9 = value,
        }
    }
    // a member function's own object is no parameter of its type
    const has_this = n == count + 1 and unit.language == .cplusplus;
    if (n != count and !has_this) return "Not all of the function's parameters are known";
    if (module.vaddr_range.max == 0) return "The function's module is not known";
    regs.rip = f.insts[0].addr;
    regs.rsp = at;
    return null;
}

/// How many parameters the type of `procedure` has; null where any number.
fn countOf(p: *const rdi.Parsed, procedure: *const rdi.format.Symbol) ?u64 {
    const node = p.element(.type_nodes, procedure.type_idx);
    const run = p.idxRunFromFirstCount(node.paramIdxRunFirst(), node.count());
    for (0..@intCast(run.len)) |i| if (p.element(.type_nodes, run.get(i)).kind == .variadic) return null;
    // a method's first is what it returns
    return if (node.kind == .method) run.len -| 1 else run.len;
}

fn returnsNothing(p: *const rdi.Parsed, procedure: *const rdi.format.Symbol) bool {
    const node = p.element(.type_nodes, procedure.type_idx);
    if (node.kind == .function) return isVoid(p, node.directTypeIdx());
    if (node.kind != .method) return false;
    const run = p.idxRunFromFirstCount(node.paramIdxRunFirst(), node.count());
    return run.len != 0 and isVoid(p, run.get(0));
}

fn isVoid(p: *const rdi.Parsed, type_idx: u32) bool {
    const kind = p.element(.type_nodes, type_idx).kind;
    return kind == .void or kind == .null;
}

const Kind = struct { size: u8, is_float: bool = false };

/// How a parameter of type `type_idx` is given, where it is in a register
/// or in eight bytes of the stack.
fn kindOf(p: *const rdi.Parsed, type_idx: u32, language: rdi.format.Language) ?Kind {
    var node = p.element(.type_nodes, type_idx);
    for (0..16) |_| {
        if (node.kind != .modifier and node.kind != .alias) break;
        node = p.element(.type_nodes, node.directTypeIdx());
    }
    const size = std.math.cast(u8, node.byte_size) orelse return null;
    switch (node.kind) {
        .f32, .f64 => return .{ .size = size, .is_float = true },
        .handle, .hresult, .char8, .char16, .char32, .uchar8, .uchar16, .uchar32, .u8, .u16, .u32, .u64, .s8, .s16, .s32, .s64, .bool, .@"enum" => return if (size != 0 and size <= 8) .{ .size = size } else null,
        .ptr, .lref, .rref => return .{ .size = 8 },
        // C++ may give the address of a copy
        .@"struct", .@"union" => return if (language == .c) switch (size) {
            1, 2, 4, 8 => .{ .size = size },
            else => null,
        } else null,
        else => return null,
    }
}

fn readInt(c: *eval.Ctx, vaddr: u64, size: u8) ?u64 {
    var buf: [8]u8 = @splat(0);
    if (size > buf.len or !c.spaceRead(c.base.thread_process_space, buf[0..size], null, .{ .min = vaddr, .max = vaddr +% size })) return null;
    return std.mem.readInt(u64, &buf, .little);
}
