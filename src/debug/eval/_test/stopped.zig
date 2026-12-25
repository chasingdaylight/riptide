//! What the evaluation tests share: a program stopped in a process the
//! test makes up, and the checks of an expression's value and type.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;

const testing = std.testing;
const core = eval.core;
const bundles = eval.bundles;

pub const module_base: u64 = 0x140000000;
pub const stack: u64 = 0x7ff000;
pub const heap: u64 = 0x500000;

pub fn value(f: *Fixture, text: []const u8) !core.Eval {
    const e = try bundles.evalFromString(&f.c, text);
    return bundles.valueEvalFromEval(&f.c, e);
}

pub fn expectGood(text: []const u8, e: core.Eval) !void {
    if (e.code != .good or e.msgs.first != null) {
        std.debug.print("`{s}`: {s}", .{ text, @tagName(e.code) });
        if (e.msgs.first) |m| std.debug.print(": {s}", .{m.text});
        std.debug.print("\n", .{});
    }
    try testing.expectEqual(core.InterpretationCode.good, e.code);
}

/// An `int` (or narrower) value is its low 32 bits, as the reference's
/// value strings read it: its arithmetic is on all 64.
pub fn expectInt(f: *Fixture, text: []const u8, want: i32) !void {
    const e = try value(f, text);
    try expectGood(text, e);
    try testing.expectEqual(want, @as(i32, @truncate(e.value.sint)));
}

pub fn expectUint(f: *Fixture, text: []const u8, want: u64) !void {
    const e = try value(f, text);
    try expectGood(text, e);
    try testing.expectEqual(want, e.value.int);
}

pub fn expectFloat(f: *Fixture, text: []const u8, want: f64) !void {
    const e = try value(f, text);
    try expectGood(text, e);
    try testing.expectEqual(want, e.value.float64);
}

pub fn expectType(f: *Fixture, text: []const u8, want: []const u8) !void {
    const e = try bundles.evalFromString(&f.c, text);
    try testing.expectEqualStrings(want, try f.typeString(e.irtree.type_key));
}

/// The first message of evaluating `text`.
pub fn message(f: *Fixture, text: []const u8) ![]const u8 {
    const e = try value(f, text);
    const m = e.msgs.first orelse return error.NoMessage;
    return m.text;
}

/// An address in the procedure named `name`, where its first variable has
/// a place, or else a little past its start.
pub fn ipIn(f: *Fixture, name: []const u8) !u64 {
    const m = f.c.matchName(name, 0, 0, eval.match.Flag.procedures, f.c.base.primary_dbg_info);
    if (m.section_kind != .procedures) return error.NoSuchProcedure;
    const proc = f.parsed.element(.procedures, m.idx);
    const start = f.parsed.firstVoffFromProcedure(proc) + 8;
    const scope = f.parsed.element(.scopes, proc.root_scope_idx);
    const loc = f.parsed.element(.local_variables, scope.local_first).location;
    if (scope.local_count == 0 or rstd.rdi.location.kind(loc) != .set) return module_base + start;
    const first = f.parsed.element(.locations_set_elements, rstd.rdi.location.setFirstIndex(loc));
    return module_base + @max(start, first.voff_first);
}

/// The address of the global named `name`.
pub fn globalAddr(f: *Fixture, name: []const u8) !u64 {
    const m = f.c.matchName(name, 0, 0, eval.match.Flag.global_vars, f.c.base.primary_dbg_info);
    if (m.section_kind != .global_variables) return error.NoSuchGlobal;
    return module_base + rstd.rdi.location.voff(f.parsed.element(.global_variables, m.idx).location);
}

/// `f`'s program stopped at `ip` in the process `p`, through the
/// evaluation scope.
pub fn stop(f: *Fixture, p: *Process, ip: u64) !void {
    return stopWith(f, p, ip, .{});
}

/// `stop`, with `options` for the scope.
pub fn stopWith(f: *Fixture, p: *Process, ip: u64, options: eval.scope.Options) !void {
    return stopWithFrames(f, p, ip, options, &.{});
}

/// `stopWith`, with the thread's stack.
pub fn stopWithFrames(f: *Fixture, p: *Process, ip: u64, options: eval.scope.Options, frames: []const eval.entry_values.Frame) !void {
    const mods = [_]eval.scope.Module{.{
        .vaddr_range = f.modules[0].vaddr_range,
        .name = "C:\\out\\prog.exe",
        .dbg_info_path = "C:\\out\\prog.rdi",
        .rdi = &f.parsed,
        .space = Process.memory,
    }};
    _ = try eval.scope.begin(&f.c, f.a(), .{
        .arch = .x64,
        .ip_vaddr = ip,
        .reg_space = Process.registers,
        .process_space = Process.memory,
        .modules = &mods,
        .spaces = p.hooks(),
        .frames = try f.a().dupe(eval.entry_values.Frame, frames),
    }, options);
}

/// prog_scale stopped with `p` at a point {3, -4, 2.5} and an array of the
/// squares of 0 to 7 at `heap + 0x100`.
pub fn stopInScale(f: *Fixture, p: *Process, options: eval.scope.Options) !void {
    p.setReg("rbp", stack);
    try p.pokeInt(f.a(), u64, stack - 8, heap);
    var point: [16]u8 = undefined;
    std.mem.writeInt(i32, point[0..4], 3, .little);
    std.mem.writeInt(i32, point[4..8], -4, .little);
    std.mem.writeInt(u64, point[8..16], @bitCast(@as(f64, 2.5)), .little);
    try p.poke(f.a(), heap, &point);
    var squares: [4 * 8]u8 = undefined;
    for (0..8) |i| std.mem.writeInt(u32, squares[i * 4 ..][0..4], @intCast(i * i), .little);
    try p.poke(f.a(), heap + 0x100, &squares);
    try stopWith(f, p, try ipIn(f, "prog_scale"), options);
}
