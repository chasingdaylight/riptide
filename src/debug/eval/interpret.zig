//! The bytecode interpreter: a stack machine over values, reading the
//! spaces through the context, and the selection of its context. Ported
//! from the RAD Debugger's `eval/eval_interpret.c` (`e_interpret`,
//! `e_select_interpret_ctx`) at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const build = @import("ir/builder.zig");
const location = @import("ir/location.zig");
const lower = @import("ir/lower.zig");
const entry_values = @import("entry_values.zig");

const Composite = @import("Composite.zig");
const unknown_bytes = @import("unknown_bytes.zig");
const Ctx = @import("Ctx.zig");
const EvalOp = core.EvalOp;
const Value = core.Value;
const Interpretation = core.Interpretation;
const IrExtKind = core.IrExtKind;

/// `E_InterpretCtx`. The bases are null where they are not known.
pub const InterpretCtx = struct {
    primary_space: core.Space = .{},
    reg_arch: core.Arch = .null,
    reg_space: core.Space = .{},
    reg_unwind_count: u64 = 0,
    module_base: ?u64 = null,
    frame_base: ?u64 = null,
    tls_base: ?u64 = null,
    cfa: u64 = 0,
    /// The selected frame and those it was called from, for what its
    /// function was given (`entry_values.zig`).
    frames: []const entry_values.Frame = &.{},
    /// How many callers up from the evaluation's own frame these are.
    entry_depth: u8 = 0,
    /// The registers are those the function began with.
    at_entry: bool = false,
    /// Infers those from the code where the debug information does not say.
    infer: bool = false,
};

const stack_cap = 128;

fn u8v(v: Value) u8 {
    return v.bytes[0];
}
fn u16v(v: Value) u16 {
    return std.mem.readInt(u16, v.bytes[0..2], .little);
}
fn u32v(v: Value) u32 {
    return std.mem.readInt(u32, v.bytes[0..4], .little);
}
fn f32v(v: Value) f32 {
    return @bitCast(u32v(v));
}
fn f64v(v: Value) f64 {
    return v.float64;
}
fn setU(v: *Value, comptime T: type, x: T) void {
    std.mem.writeInt(T, v.bytes[0..@sizeOf(T)], x, .little);
}
fn setF32(v: *Value, x: f32) void {
    setU(v, u32, @bitCast(x));
}

/// A float as an integer as C converts it: truncated toward zero, and
/// clamped where C's result would be undefined.
fn intFromFloat(comptime T: type, x: anytype) T {
    if (std.math.isNan(x)) return 0;
    const lo: @TypeOf(x) = @floatFromInt(std.math.minInt(T));
    const hi: @TypeOf(x) = @floatFromInt(std.math.maxInt(T));
    if (x <= lo) return std.math.minInt(T);
    if (x >= hi) return std.math.maxInt(T);
    return @intFromFloat(x);
}

fn shift(comptime T: type, left: bool, x: T, by: T) T {
    const Bits = std.math.Log2Int(T);
    const n: u64 = @as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(by));
    if (n >= @bitSizeOf(T)) {
        // C leaves these undefined; shifted out entirely
        return if (left) 0 else if (@typeInfo(T).int.signedness == .signed and x < 0) -1 else 0;
    }
    const s: Bits = @intCast(n);
    return if (left) x << s else x >> s;
}

/// `a / b`, or `a % b` where `rem`, of the signed integers of `size`
/// bytes in the low bytes of `a` and `b`, truncated toward zero as in C
/// and sign-extended (emanspeaks, #326; the reference divides them as
/// unsigned). `b` is not zero.
fn divSigned(size: u64, a: u64, b: u64, rem: bool) u64 {
    return switch (size) {
        1 => divSignedAs(i8, a, b, rem),
        2 => divSignedAs(i16, a, b, rem),
        4 => divSignedAs(i32, a, b, rem),
        else => divSignedAs(i64, a, b, rem),
    };
}

fn divSignedAs(comptime T: type, a: u64, b: u64, rem: bool) u64 {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const x: T = @bitCast(@as(U, @truncate(a)));
    const y: T = @bitCast(@as(U, @truncate(b)));
    // the minimum over -1 wraps, where the processor would fault
    const q: T = if (y == -1) 0 -% x else @divTrunc(x, y);
    const r: T = if (y == -1) 0 else @rem(x, y);
    const out: i64 = if (rem) r else q;
    return @bitCast(out);
}

/// `e_select_interpret_ctx`: `ctx` selected, its frame base that of the
/// procedure at `ip_voff` of `primary_rdi`, or null where that does not
/// evaluate.
pub fn selectInterpret(c: *Ctx, ctx: InterpretCtx, primary_rdi: *const rstd.rdi.Parsed, ip_voff: u64) std.mem.Allocator.Error!void {
    c.interp = ctx;
    var scratch: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch.deinit();
    const proc = primary_rdi.procedureFromVoff(ip_voff);
    const loc = primary_rdi.locationFromLocationVoff(proc.location, ip_voff);
    const oplist = try location.oplistFromLocation(scratch.allocator(), primary_rdi, loc);
    const bytecode = try lower.bytecodeFromOplist(scratch.allocator(), &oplist);
    const frame_base = try interpretNumber(c, bytecode);
    c.interp.frame_base = if (frame_base.code == .good) frame_base.value.int else null;
}

/// `interpret` for a number or an address: not good where a byte of it is
/// not known.
pub fn interpretNumber(c: *Ctx, bytecode: []const u8) std.mem.Allocator.Error!Interpretation {
    var result = try interpret(c, bytecode);
    if (result.code == .good and result.unknown & unknown_bytes.low(8) != 0) result.code = .unknown_value;
    return result;
}

/// `e_interpret`: runs `bytecode`; the value is the bottom of the stack,
/// and the space is the one last selected.
pub fn interpret(c: *Ctx, bytecode: []const u8) std.mem.Allocator.Error!Interpretation {
    var result: Interpretation = .{};
    var stack: [stack_cap]Value = undefined;
    // the bytes of each that are not known; not the reference's
    var unknown: [stack_cap]u64 = undefined;
    var stack_count: usize = 0;
    var selected_space: core.Space = .{};
    if (bytecode.len != 0) selected_space = c.interp.primary_space;
    var base_off: u64 = c.interp.module_base orelse 0;
    var composite: Composite = .{};

    var ptr: usize = 0;
    const opl = bytecode.len;
    run: while (ptr < opl) {
        const op: EvalOp = @fromBackingInt(bytecode[ptr]);
        var decodes: usize = 0;
        var pops: usize = 0;
        var pushes: usize = 0;
        if (@backingInt(op) < EvalOp.count) {
            const info = op.info();
            decodes = info.decodes;
            pops = info.pops;
            pushes = info.pushes;
        } else if (op == IrExtKind.set_space) {
            decodes = 32;
        } else if (op == IrExtKind.set_base_off) {
            decodes = 8;
        } else {
            result.code = .bad_op;
            break :run;
        }
        ptr += 1;

        // decode
        var imm: Value = .zero;
        if (ptr + decodes > opl) {
            result.code = .bad_op;
            break :run;
        }
        @memcpy(imm.bytes[0..decodes], bytecode[ptr..][0..decodes]);
        ptr += decodes;
        const type_group: core.EvalTypeGroup = @fromBackingInt(imm.bytes[0]);
        const op_size: u64 = imm.bytes[1];

        // pop
        if (pops > stack_count) {
            result.code = .bad_op;
            break :run;
        }
        stack_count -= pops;
        composite.below(stack_count);
        const svals = stack[stack_count..][0..pops];
        const sunknown = unknown[stack_count..][0..pops];

        var nval: Value = .zero;
        var nunknown: u64 = 0;
        // why there is no value, where a piece can do without
        var missing: core.InterpretationCode = .good;
        const int_group = type_group == .u or type_group == .s;
        if (op == IrExtKind.set_space) {
            selected_space = build.spaceFromValue(imm);
        } else if (op == IrExtKind.set_base_off) {
            base_off = imm.int;
        } else if (unknown_bytes.through(op, imm.int, svals, sunknown)) |u| {
            nunknown = u;
        } else {
            missing = .unknown_value;
        }
        if (missing == .good and @backingInt(op) < EvalOp.count) switch (op) {
            .stop => break :run,
            // rstd's converter marks a guess by it
            .noop => result.inferred = true,
            .cond => if (svals[0].int != 0) {
                ptr +|= @intCast(imm.int);
            },
            .skip => ptr +|= @intCast(imm.int),
            .mem_read => {
                const addr = svals[0].int;
                const size = @min(imm.int, 64);
                if (!c.spaceRead(selected_space, nval.bytes[0..@intCast(size)], null, .{ .min = addr, .max = addr +% size })) {
                    missing = .bad_mem_read;
                }
            },
            .reg_read => {
                const rdi_code: u8 = @truncate(imm.int);
                const byte_size: u8 = @truncate(imm.int >> 8);
                const byte_off: u8 = @truncate(imm.int >> 16);
                var good = false;
                if (c.interp.at_entry) {
                    if (@as(u32, byte_off) + byte_size <= 8) if (try entry_values.register(c, rdi_code)) |h| {
                        if (h.inferred) result.inferred = true;
                        @memcpy(nval.bytes[0..byte_size], std.mem.asBytes(&std.mem.nativeToLittle(u64, h.value))[byte_off..][0..byte_size]);
                        good = true;
                    };
                } else if (c.interp.entry_depth != 0 and !entry_values.isKeptRegister(rdi_code)) {
                    // a caller's, lost by its call, though GCC names it
                } else if (byte_size <= 64) good = readRegister(c, c.interp.reg_space, rdi_code, byte_off, nval.bytes[0..byte_size]);
                if (!good) missing = .bad_reg_read;
            },
            .frame_off => {
                const fb = c.interp.frame_base orelse {
                    result.code = .bad_frame_base;
                    break :run;
                };
                nval.int = fb +% imm.int;
            },
            .module_off => nval.int = base_off +% imm.int,
            .tls_off => {
                const tb = c.interp.tls_base orelse {
                    result.code = .bad_tls_base;
                    break :run;
                };
                nval.int = tb +% imm.int;
            },
            .const_u8, .const_u16, .const_u32, .const_u64, .const_u128 => nval = imm,
            .const_string => {
                const src_size = imm.int;
                const avail = opl - ptr;
                const n: usize = @intCast(@min(@min(64, src_size), avail));
                @memcpy(nval.bytes[0..n], bytecode[ptr..][0..n]);
                ptr +|= @intCast(@min(src_size, avail));
            },
            .abs => switch (type_group) {
                .f32 => setF32(&nval, @abs(f32v(svals[0]))),
                .f64 => nval.float64 = @abs(f64v(svals[0])),
                else => nval.sint = if (svals[0].sint < 0) -%svals[0].sint else svals[0].sint,
            },
            .neg => switch (type_group) {
                .f32 => setF32(&nval, -f32v(svals[0])),
                .f64 => nval.float64 = -f64v(svals[0]),
                else => nval.int = (~svals[0].int) +% 1,
            },
            .add => switch (type_group) {
                .f32 => setF32(&nval, f32v(svals[0]) + f32v(svals[1])),
                .f64 => nval.float64 = f64v(svals[0]) + f64v(svals[1]),
                else => nval.int = svals[0].int +% svals[1].int,
            },
            .sub => switch (type_group) {
                .f32 => setF32(&nval, f32v(svals[0]) - f32v(svals[1])),
                .f64 => nval.float64 = f64v(svals[0]) - f64v(svals[1]),
                else => nval.int = svals[0].int -% svals[1].int,
            },
            .mul => switch (type_group) {
                .f32 => setF32(&nval, f32v(svals[0]) * f32v(svals[1])),
                .f64 => nval.float64 = f64v(svals[0]) * f64v(svals[1]),
                else => nval.int = svals[0].int *% svals[1].int,
            },
            .div => switch (type_group) {
                .f32 => {
                    if (f32v(svals[1]) == 0) {
                        result.code = .divide_by_zero;
                        break :run;
                    }
                    setF32(&nval, f32v(svals[0]) / f32v(svals[1]));
                },
                .f64 => {
                    if (f64v(svals[1]) == 0) {
                        result.code = .divide_by_zero;
                        break :run;
                    }
                    nval.float64 = f64v(svals[0]) / f64v(svals[1]);
                },
                .u, .s => {
                    if (svals[1].int == 0) {
                        result.code = .divide_by_zero;
                        break :run;
                    }
                    nval.int = if (type_group == .s) divSigned(op_size, svals[0].int, svals[1].int, false) else svals[0].int / svals[1].int;
                },
                else => {
                    result.code = .bad_op_types;
                    break :run;
                },
            },
            .mod => {
                if (!int_group) {
                    result.code = .bad_op_types;
                    break :run;
                }
                // a zero divisor leaves zero, as in the reference
                if (svals[1].int != 0) nval.int = if (type_group == .s) divSigned(op_size, svals[0].int, svals[1].int, true) else svals[0].int % svals[1].int;
            },
            .lshift, .rshift => {
                const left = op == .lshift;
                if (type_group == .u) {
                    switch (op_size) {
                        1 => nval.bytes[0] = shift(u8, left, u8v(svals[0]), u8v(svals[1])),
                        2 => setU(&nval, u16, shift(u16, left, u16v(svals[0]), u16v(svals[1]))),
                        4 => setU(&nval, u32, shift(u32, left, u32v(svals[0]), u32v(svals[1]))),
                        8 => nval.int = shift(u64, left, svals[0].int, svals[1].int),
                        else => {},
                    }
                } else if (type_group == .s) {
                    switch (op_size) {
                        1 => nval.bytes[0] = @bitCast(shift(i8, left, @bitCast(u8v(svals[0])), @bitCast(u8v(svals[1])))),
                        2 => setU(&nval, u16, @bitCast(shift(i16, left, @bitCast(u16v(svals[0])), @bitCast(u16v(svals[1]))))),
                        4 => setU(&nval, u32, @bitCast(shift(i32, left, @bitCast(u32v(svals[0])), @bitCast(u32v(svals[1]))))),
                        8 => nval.sint = shift(i64, left, svals[0].sint, svals[1].sint),
                        else => {},
                    }
                } else {
                    result.code = .bad_op_types;
                    break :run;
                }
            },
            .bit_and, .bit_or, .bit_xor, .bit_not, .log_and, .log_or, .log_not => {
                if (!int_group) {
                    result.code = .bad_op_types;
                    break :run;
                }
                nval.int = switch (op) {
                    .bit_and => svals[0].int & svals[1].int,
                    .bit_or => svals[0].int | svals[1].int,
                    .bit_xor => svals[0].int ^ svals[1].int,
                    .bit_not => ~svals[0].int,
                    .log_and => @intFromBool(svals[0].int != 0 and svals[1].int != 0),
                    .log_or => @intFromBool(svals[0].int != 0 or svals[1].int != 0),
                    else => @intFromBool(svals[0].int == 0),
                };
            },
            .eq_eq => nval.int = @intFromBool(std.mem.eql(u64, &svals[0].u512, &svals[1].u512)),
            .nt_eq => nval.int = @intFromBool(!std.mem.eql(u64, &svals[0].u512, &svals[1].u512)),
            .ls_eq, .gr_eq, .less, .grtr => {
                const order: std.math.Order = switch (type_group) {
                    .f32 => std.math.order(f32v(svals[0]), f32v(svals[1])),
                    .f64 => std.math.order(f64v(svals[0]), f64v(svals[1])),
                    .u => std.math.order(svals[0].int, svals[1].int),
                    .s => std.math.order(svals[0].sint, svals[1].sint),
                    else => {
                        result.code = .bad_op_types;
                        break :run;
                    },
                };
                // a NaN compares false, as in C
                const nan = switch (type_group) {
                    .f32 => std.math.isNan(f32v(svals[0])) or std.math.isNan(f32v(svals[1])),
                    .f64 => std.math.isNan(f64v(svals[0])) or std.math.isNan(f64v(svals[1])),
                    else => false,
                };
                nval.int = @intFromBool(!nan and switch (op) {
                    .ls_eq => order != .gt,
                    .gr_eq => order != .lt,
                    .less => order == .lt,
                    else => order == .gt,
                });
            },
            .trunc, .trunc_signed => if (imm.int > 0) {
                const mask: u64 = if (imm.int < 64) ~@as(u64, 0) >> @intCast(64 - imm.int) else 0;
                var high: u64 = 0;
                if (op == .trunc_signed and imm.int <= 64 and svals[0].int & (@as(u64, 1) << @intCast(imm.int - 1)) != 0) high = ~mask;
                nval.int = high | (svals[0].int & mask);
            },
            .convert => {
                const in: core.EvalTypeGroup = @fromBackingInt(@as(u8, @truncate(imm.int)));
                const out: core.EvalTypeGroup = @fromBackingInt(@as(u8, @truncate(imm.int >> 8)));
                if (in != out) convert(&nval, svals[0], in, out);
            },
            .pick => {
                if (stack_count <= imm.int) {
                    result.code = .bad_op;
                    break :run;
                }
                const from = stack_count - @as(usize, @intCast(imm.int)) - 1;
                nval = stack[from];
                nunknown = unknown[from];
            },
            .pop => {},
            .value_read => {
                const n = imm.int;
                const off = svals[0].int;
                if (off <= 64 and n <= 64 - off) {
                    const src = svals[1];
                    @memcpy(nval.bytes[0..@intCast(n)], src.bytes[@intCast(off)..][0..@intCast(n)]);
                }
            },
            .byte_swap => switch (imm.int) {
                2 => setU(&nval, u16, @byteSwap(u16v(svals[0]))),
                4 => setU(&nval, u32, @byteSwap(u32v(svals[0]))),
                8 => nval.int = @byteSwap(svals[0].int),
                else => {
                    result.code = .bad_op;
                    break :run;
                },
            },
            .call_site_value => {
                // what the embedded bytecode computes with the registers the
                // function began with, where the reference fails
                const sub_size: usize = u32v(imm);
                if (sub_size > opl - ptr or c.interp.at_entry) {
                    result.code = .malformed_bytecode;
                    break :run;
                }
                c.interp.at_entry = true;
                defer c.interp.at_entry = false;
                const sub = try interpret(c, bytecode[ptr..][0..sub_size]);
                ptr += sub_size;
                missing = sub.code;
                nval = sub.value;
                nunknown = sub.unknown;
                if (sub.inferred) result.inferred = true;
                // which the format's table does not count
                pushes = 1;
            },
            .partial_value, .partial_value_bit => {
                const bits = if (op == .partial_value) imm.int * 8 else imm.int >> 32;
                const from = if (op == .partial_value) 0 else imm.int & std.math.maxInt(u32);
                stack_count = composite.take(stack[0..stack_count], unknown[0..stack_count], bits, from) orelse {
                    result.code = .bad_op;
                    break :run;
                };
            },
            .swap => {
                // the popped pair pushed back exchanged (emanspeaks, #326;
                // the reference swaps the two values below it)
                std.mem.swap(Value, &svals[0], &svals[1]);
                std.mem.swap(u64, &sunknown[0], &sunknown[1]);
                stack_count += 2;
            },
            .push_cfa => nval.int = c.interp.cfa,
            else => {},
        };
        if (missing != .good) {
            if (!unknown_bytes.inPiece(bytecode[ptr..])) {
                result.code = missing;
                break :run;
            }
            nval = .zero;
            nunknown = unknown_bytes.all;
        }

        // push (only single pushes, as in the reference)
        if (pushes == 1) {
            if (stack_count >= stack_cap) {
                result.code = .insufficient_stack_space;
                break :run;
            }
            stack[stack_count] = nval;
            unknown[stack_count] = nunknown;
            stack_count += 1;
        }
    }

    if (stack_count >= 1) {
        result.value = stack[0];
        result.unknown = unknown[0];
    }
    result.space = selected_space;
    return result;
}

/// The bytes from `off` on of the register of RDI code `rdi_code` in
/// `space`; false where they cannot be read.
pub fn readRegister(c: *Ctx, space: core.Space, rdi_code: u8, off: u8, out: []u8) bool {
    const arch = c.interp.reg_arch;
    const info = rstd.arch.infoFromArch(arch);
    const code = rstd.arch.regCodeFromRdi(arch, rdi_code);
    if (code >= info.regCodeCount()) return false;
    const min = @as(u64, info.ranges[code].min) + off;
    return c.spaceRead(space, out, null, .{ .min = min, .max = min + out.len });
}

fn convert(nval: *Value, v: Value, in: core.EvalTypeGroup, out: core.EvalTypeGroup) void {
    switch (out) {
        .u => switch (in) {
            .f32 => nval.int = @bitCast(intFromFloat(i64, f32v(v))),
            .f64 => nval.int = @bitCast(intFromFloat(i64, f64v(v))),
            else => {},
        },
        .s => switch (in) {
            .f32 => nval.sint = intFromFloat(i64, f32v(v)),
            .f64 => nval.sint = intFromFloat(i64, f64v(v)),
            else => {},
        },
        .f32 => switch (in) {
            .u => setF32(nval, @floatFromInt(v.int)),
            .s => setF32(nval, @floatFromInt(v.sint)),
            .f64 => setF32(nval, @floatCast(f64v(v))),
            else => {},
        },
        .f64 => switch (in) {
            .u => nval.float64 = @floatFromInt(v.int),
            .s => nval.float64 = @floatFromInt(v.sint),
            .f32 => nval.float64 = f32v(v),
            else => {},
        },
        else => {},
    }
}
