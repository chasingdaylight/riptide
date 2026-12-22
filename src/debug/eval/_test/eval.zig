//! Evaluation from text to values: arithmetic, then globals, locals,
//! members, elements, pointers and registers of rstd's C and Zig test
//! programs, stopped in a process whose memory and registers are bytes
//! the tests supply.
// cspell:ignore voff rbp irtree vaddr

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;

const testing = std.testing;
const core = eval.core;
const bundles = eval.bundles;

const module_base: u64 = 0x140000000;
const stack: u64 = 0x7ff000;
const heap: u64 = 0x500000;

fn value(f: *Fixture, text: []const u8) !core.Eval {
    const e = try bundles.evalFromString(&f.c, text);
    return bundles.valueEvalFromEval(&f.c, e);
}

fn expectGood(text: []const u8, e: core.Eval) !void {
    if (e.code != .good or e.msgs.first != null) {
        std.debug.print("`{s}`: {s}", .{ text, @tagName(e.code) });
        if (e.msgs.first) |m| std.debug.print(": {s}", .{m.text});
        std.debug.print("\n", .{});
    }
    try testing.expectEqual(core.InterpretationCode.good, e.code);
}

/// An `int` (or narrower) value is its low 32 bits, as the reference's
/// value strings read it: its arithmetic is on all 64.
fn expectInt(f: *Fixture, text: []const u8, want: i32) !void {
    const e = try value(f, text);
    try expectGood(text, e);
    try testing.expectEqual(want, @as(i32, @truncate(e.value.sint)));
}

fn expectUint(f: *Fixture, text: []const u8, want: u64) !void {
    const e = try value(f, text);
    try expectGood(text, e);
    try testing.expectEqual(want, e.value.int);
}

fn expectFloat(f: *Fixture, text: []const u8, want: f64) !void {
    const e = try value(f, text);
    try expectGood(text, e);
    try testing.expectEqual(want, e.value.float64);
}

fn expectType(f: *Fixture, text: []const u8, want: []const u8) !void {
    const e = try bundles.evalFromString(&f.c, text);
    try testing.expectEqualStrings(want, try f.typeString(e.irtree.type_key));
}

/// The first message of evaluating `text`.
fn message(f: *Fixture, text: []const u8) ![]const u8 {
    const e = try value(f, text);
    const m = e.msgs.first orelse return error.NoMessage;
    return m.text;
}

/// The address of the procedure named `name`, a little past its start.
fn ipIn(f: *Fixture, name: []const u8) !u64 {
    const m = f.c.matchName(name, 0, 0, eval.match.Flag.procedures, f.c.base.primary_dbg_info);
    if (m.section_kind != .procedures) return error.NoSuchProcedure;
    return module_base + f.parsed.firstVoffFromProcedure(f.parsed.element(.procedures, m.idx)) + 8;
}

/// The address of the global named `name`.
fn globalAddr(f: *Fixture, name: []const u8) !u64 {
    const m = f.c.matchName(name, 0, 0, eval.match.Flag.global_vars, f.c.base.primary_dbg_info);
    if (m.section_kind != .global_variables) return error.NoSuchGlobal;
    return module_base + rstd.rdi.location.voff(f.parsed.element(.global_variables, m.idx).location);
}

/// `f`'s program stopped at `ip` in the process `p`, through the
/// evaluation scope.
fn stop(f: *Fixture, p: *Process, ip: u64) !void {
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
    });
}

test "arithmetic, comparisons and casts" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, module_base);
    defer f.deinit();
    try expectInt(&f, "1 + 2*3", 7);
    try expectInt(&f, "(1 << 4) | 3", 19);
    try expectInt(&f, "100 / 7", 14);
    try expectInt(&f, "100 % 7", 2);
    try expectInt(&f, "-5 + 2", -3);
    try expectInt(&f, "~0 & 0xff", 255);
    try expectInt(&f, "3 > 2", 1);
    try expectInt(&f, "3 == 4", 0);
    try expectInt(&f, "1 ? 5 : 6", 5);
    try expectInt(&f, "sizeof(int)", 4);
    try expectInt(&f, "(char)300", 44);
    try expectFloat(&f, "1.5 + 2.25", 3.75);
    try expectType(&f, "1.5 + 2.25", "float64");
    try expectType(&f, "3 > 2", "bool");
    const div = try value(&f, "1 / 0");
    try testing.expectEqual(core.InterpretationCode.divide_by_zero, div.code);
}

test "C: globals and constants of the module" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, module_base);
    defer f.deinit();
    var p: Process = .{};
    try p.pokeInt(f.a(), u32, try globalAddr(&f, "prog_counter"), 1234);
    try p.poke(f.a(), try globalAddr(&f, "prog_name"), "prog\x00");
    try stop(&f, &p, try ipIn(&f, "main"));

    try expectUint(&f, "prog_counter", 1234);
    // a change to memory moves the space's generation: the cache reads again
    try p.pokeInt(f.a(), u32, try globalAddr(&f, "prog_counter"), 99);
    try expectUint(&f, "prog_counter", 99);
    try p.pokeInt(f.a(), u32, try globalAddr(&f, "prog_counter"), 1234);
    try expectType(&f, "prog_counter", "int32");
    try expectUint(&f, "prog_counter + 1", 1235);
    try expectUint(&f, "prog_name[1]", 'r');
    try expectUint(&f, "sizeof(prog_name)", 5);
    try expectUint(&f, "&prog_counter", try globalAddr(&f, "prog_counter"));
    try testing.expectEqualStrings("`nothing_here` could not be found.", try message(&f, "nothing_here"));
}

test "C: locals, members and pointers followed" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, module_base);
    defer f.deinit();
    var p: Process = .{};
    // prog_scale(struct point *p, double k): p at [rbp-8], k at [rbp-16]
    p.setReg("rbp", stack);
    p.setReg("rsp", stack - 0x40);
    p.setReg("rax", 0x1_0000_0102);
    try p.pokeInt(f.a(), u64, stack - 8, heap);
    try p.pokeInt(f.a(), u64, stack - 16, @bitCast(@as(f64, 1.5)));
    var point: [16]u8 = undefined;
    std.mem.writeInt(i32, point[0..4], 3, .little);
    std.mem.writeInt(i32, point[4..8], -4, .little);
    std.mem.writeInt(u64, point[8..16], @bitCast(@as(f64, 2.5)), .little);
    try p.poke(f.a(), heap, &point);
    try stop(&f, &p, try ipIn(&f, "prog_scale"));

    try expectUint(&f, "rbp", stack);
    try expectUint(&f, "rsp", stack - 0x40);
    try expectUint(&f, "eax", 0x102);
    try expectUint(&f, "al", 2);
    try expectUint(&f, "rax >> 32", 1);
    try expectUint(&f, "p", heap);
    try expectFloat(&f, "k", 1.5);
    try expectFloat(&f, "k * 2", 3.0);
    try expectInt(&f, "p->x", 3);
    try expectInt(&f, "p->y", -4);
    try expectInt(&f, "(*p).y", -4);
    try expectInt(&f, "p[0].x", 3);
    try expectFloat(&f, "p->weight", 2.5);
    try expectFloat(&f, "p->weight * k", 3.75);
    try expectInt(&f, "p->x + p->y * 10", -37);
    try expectUint(&f, "&p->y", heap + 4);
    try expectUint(&f, "sizeof(*p)", 16);
    try expectType(&f, "p", "point *");
    try expectType(&f, "p->weight", "double");
    // `sum` is prog_add's
    try testing.expectEqualStrings("`sum` could not be found.", try message(&f, "sum"));
}

test "C: an array's elements, and what the cache keeps" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, module_base);
    defer f.deinit();
    var p: Process = .{};
    p.setReg("rbp", stack);
    // prog_add(int a, int b): a at [rbp-4], b at [rbp-8]
    try p.pokeInt(f.a(), i32, stack - 4, 20);
    try p.pokeInt(f.a(), i32, stack - 8, 22);
    var squares: [4 * 8]u8 = undefined;
    for (0..8) |i| std.mem.writeInt(u32, squares[i * 4 ..][0..4], @intCast(i * i), .little);
    try p.poke(f.a(), heap, &squares);
    try stop(&f, &p, try ipIn(&f, "prog_add"));

    try expectInt(&f, "a + b", 42);
    // `a :` would read as a qualifier, as in the reference
    try expectInt(&f, "a > b ? (a) : b", 22);
    try expectInt(&f, "a < b ? (a) : b", 20);
    for (0..8) |i| {
        var buf: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "((int *)0x{x})[{d}]", .{ heap, i });
        try expectUint(&f, text, i * i);
    }
    try expectUint(&f, "*((unsigned int *)0x500000 + 3)", 9);
    // the same text is the same key
    const k1 = try bundles.keyFromString(&f.c, "a + b");
    const k2 = try bundles.keyFromString(&f.c, "a + b");
    try testing.expectEqual(k1, k2);
    // memory that is not there: the value stays an offset, and a read
    // in the bytecode fails
    // (`*(int *)0x10` would read as `(int *)*0x10`, as in the reference)
    const unread = try value(&f, "*((int *)0x10)");
    try testing.expectEqual(core.Mode.offset, unread.irtree.mode);
    const bad = try value(&f, "*((int *)0x10) + 1");
    try testing.expectEqual(core.InterpretationCode.bad_mem_read, bad.code);
}

test "Zig: a slice's parts, a pointer to a struct, and a global" {
    var f: Fixture = undefined;
    try f.init(bins.prog_zig_pdb, bins.prog_zig_image, module_base);
    defer f.deinit();
    var p: Process = .{};
    // sliceLen(s: []const u8, opt: ?u32, p: *const Point): s at [rbp-48],
    // p at [rbp+48], extra at [rbp-8]
    p.setReg("rbp", stack);
    var slice: [16]u8 = undefined;
    std.mem.writeInt(u64, slice[0..8], heap + 0x100, .little);
    std.mem.writeInt(u64, slice[8..16], 2, .little);
    try p.poke(f.a(), stack - 48, &slice);
    try p.poke(f.a(), heap + 0x100, "hi");
    try p.pokeInt(f.a(), u64, stack + 48, heap);
    try stop(&f, &p, try ipIn(&f, "sliceLen"));
    // Zig orders a struct's fields as it likes: the offsets are the PDB's
    const point_key = (try bundles.evalFromString(&f.c, "*p")).irtree.type_key;
    var point: [16]u8 = undefined;
    const x = try eval.types.cache.memberFromName(&f.c, point_key, "x");
    const y = try eval.types.cache.memberFromName(&f.c, point_key, "y");
    const weight = try eval.types.cache.memberFromName(&f.c, point_key, "weight");
    std.mem.writeInt(i32, point[@intCast(x.off)..][0..4], 1, .little);
    std.mem.writeInt(i32, point[@intCast(y.off)..][0..4], 2, .little);
    std.mem.writeInt(u64, point[@intCast(weight.off)..][0..8], @bitCast(@as(f64, 0.5)), .little);
    try p.poke(f.a(), heap, &point);
    try p.pokeInt(f.a(), u64, stack - 8, 77);
    try p.pokeInt(f.a(), u32, try globalAddr(&f, "counter"), 9);

    try expectType(&f, "s", "[]const u8");
    try expectType(&f, "p", "prog.Point *");
    try expectUint(&f, "s.len", 2);
    try expectUint(&f, "s.ptr", heap + 0x100);
    try expectUint(&f, "s.ptr[1]", 'i');
    try expectUint(&f, "*s.ptr", 'h');
    try expectInt(&f, "p.x + p.y", 3);
    try expectInt(&f, "p->y", 2);
    try expectFloat(&f, "p.weight", 0.5);
    try expectUint(&f, "extra", 77);
    try expectUint(&f, "counter", 9);
    try expectUint(&f, "extra + counter", 86);
}
