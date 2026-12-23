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
const s = @import("stopped.zig");

const testing = std.testing;
const core = eval.core;
const bundles = eval.bundles;

test "arithmetic, comparisons and casts" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    try s.expectInt(&f, "1 + 2*3", 7);
    try s.expectInt(&f, "(1 << 4) | 3", 19);
    try s.expectInt(&f, "100 / 7", 14);
    try s.expectInt(&f, "100 % 7", 2);
    try s.expectInt(&f, "-5 + 2", -3);
    try s.expectInt(&f, "~0 & 0xff", 255);
    try s.expectInt(&f, "3 > 2", 1);
    try s.expectInt(&f, "3 == 4", 0);
    try s.expectInt(&f, "1 ? 5 : 6", 5);
    try s.expectInt(&f, "sizeof(int)", 4);
    try s.expectInt(&f, "(char)300", 44);
    try s.expectFloat(&f, "1.5 + 2.25", 3.75);
    try s.expectType(&f, "1.5 + 2.25", "float64");
    try s.expectType(&f, "3 > 2", "bool");
    const div = try s.value(&f, "1 / 0");
    try testing.expectEqual(core.InterpretationCode.divide_by_zero, div.code);
}

test "C: globals and constants of the module" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try p.pokeInt(f.a(), u32, try s.globalAddr(&f, "prog_counter"), 1234);
    try p.poke(f.a(), try s.globalAddr(&f, "prog_name"), "prog\x00");
    try s.stop(&f, &p, try s.ipIn(&f, "main"));

    try s.expectUint(&f, "prog_counter", 1234);
    // a change to memory moves the space's generation: the cache reads again
    try p.pokeInt(f.a(), u32, try s.globalAddr(&f, "prog_counter"), 99);
    try s.expectUint(&f, "prog_counter", 99);
    try p.pokeInt(f.a(), u32, try s.globalAddr(&f, "prog_counter"), 1234);
    try s.expectType(&f, "prog_counter", "int32");
    try s.expectUint(&f, "prog_counter + 1", 1235);
    try s.expectUint(&f, "prog_name[1]", 'r');
    try s.expectUint(&f, "sizeof(prog_name)", 5);
    try s.expectUint(&f, "&prog_counter", try s.globalAddr(&f, "prog_counter"));
    try testing.expectEqualStrings("`nothing_here` could not be found.", try s.message(&f, "nothing_here"));
}

test "C: locals, members and pointers followed" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    // prog_scale(struct point *p, double k): p at [rbp-8], k at [rbp-16]
    p.setReg("rbp", s.stack);
    p.setReg("rsp", s.stack - 0x40);
    p.setReg("rax", 0x1_0000_0102);
    try p.pokeInt(f.a(), u64, s.stack - 8, s.heap);
    try p.pokeInt(f.a(), u64, s.stack - 16, @bitCast(@as(f64, 1.5)));
    var point: [16]u8 = undefined;
    std.mem.writeInt(i32, point[0..4], 3, .little);
    std.mem.writeInt(i32, point[4..8], -4, .little);
    std.mem.writeInt(u64, point[8..16], @bitCast(@as(f64, 2.5)), .little);
    try p.poke(f.a(), s.heap, &point);
    try s.stop(&f, &p, try s.ipIn(&f, "prog_scale"));

    try s.expectUint(&f, "rbp", s.stack);
    try s.expectUint(&f, "rsp", s.stack - 0x40);
    try s.expectUint(&f, "eax", 0x102);
    try s.expectUint(&f, "al", 2);
    try s.expectUint(&f, "rax >> 32", 1);
    try s.expectUint(&f, "p", s.heap);
    try s.expectFloat(&f, "k", 1.5);
    try s.expectFloat(&f, "k * 2", 3.0);
    try s.expectInt(&f, "p->x", 3);
    try s.expectInt(&f, "p->y", -4);
    try s.expectInt(&f, "(*p).y", -4);
    try s.expectInt(&f, "p[0].x", 3);
    try s.expectFloat(&f, "p->weight", 2.5);
    try s.expectFloat(&f, "p->weight * k", 3.75);
    try s.expectInt(&f, "p->x + p->y * 10", -37);
    try s.expectUint(&f, "&p->y", s.heap + 4);
    try s.expectUint(&f, "sizeof(*p)", 16);
    try s.expectType(&f, "p", "point *");
    try s.expectType(&f, "p->weight", "double");
    // `sum` is prog_add's
    try testing.expectEqualStrings("`sum` could not be found.", try s.message(&f, "sum"));
}

test "C: an array's elements, and what the cache keeps" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    p.setReg("rbp", s.stack);
    // prog_add(int a, int b): a at [rbp-4], b at [rbp-8]
    try p.pokeInt(f.a(), i32, s.stack - 4, 20);
    try p.pokeInt(f.a(), i32, s.stack - 8, 22);
    var squares: [4 * 8]u8 = undefined;
    for (0..8) |i| std.mem.writeInt(u32, squares[i * 4 ..][0..4], @intCast(i * i), .little);
    try p.poke(f.a(), s.heap, &squares);
    try s.stop(&f, &p, try s.ipIn(&f, "prog_add"));

    try s.expectInt(&f, "a + b", 42);
    try s.expectInt(&f, "a > b ? a : b", 22);
    try s.expectInt(&f, "a < b ? a : b", 20);
    try s.expectInt(&f, "!!a", 1);
    try s.expectInt(&f, "-*&a", -20);
    // signed division truncates toward zero, as in C (#326)
    try s.expectInt(&f, "(a - 26) / 3", -2);
    try s.expectInt(&f, "(a - 27) % 3", -1);
    try s.expectInt(&f, "(a - 27) / 2", -3);
    try s.expectInt(&f, "(a - 27) % 2", -1);
    try s.expectInt(&f, "a / (b - 24)", -10);
    try s.expectInt(&f, "(a - 27) / (b - 24)", 3);
    try s.expectInt(&f, "(a - 26) / 3 < 0", 1);
    for (0..8) |i| {
        var buf: [64]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "((int *)0x{x})[{d}]", .{ s.heap, i });
        try s.expectUint(&f, text, i * i);
    }
    try s.expectUint(&f, "*((unsigned int *)0x500000 + 3)", 9);
    // the same text is the same key
    const k1 = try bundles.keyFromString(&f.c, "a + b");
    const k2 = try bundles.keyFromString(&f.c, "a + b");
    try testing.expectEqual(k1, k2);
    // memory that is not there: the value stays an offset, and a read
    // in the bytecode fails
    const unread = try s.value(&f, "*(int *)0x10");
    try testing.expectEqual(core.Mode.offset, unread.irtree.mode);
    const bad = try s.value(&f, "*(int *)0x10 + 1");
    try testing.expectEqual(core.InterpretationCode.bad_mem_read, bad.code);
}

test "Zig: a slice's parts, a pointer to a struct, and a global" {
    var f: Fixture = undefined;
    try f.init(bins.prog_zig_pdb, bins.prog_zig_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    // sliceLen(s: []const u8, opt: ?u32, p: *const Point): s at [rbp-48],
    // p at [rbp+48], extra at [rbp-8]
    p.setReg("rbp", s.stack);
    var slice: [16]u8 = undefined;
    std.mem.writeInt(u64, slice[0..8], s.heap + 0x100, .little);
    std.mem.writeInt(u64, slice[8..16], 2, .little);
    try p.poke(f.a(), s.stack - 48, &slice);
    try p.poke(f.a(), s.heap + 0x100, "hi");
    try p.pokeInt(f.a(), u64, s.stack + 48, s.heap);
    try s.stop(&f, &p, try s.ipIn(&f, "sliceLen"));
    // Zig orders a struct's fields as it likes: the offsets are the PDB's
    const point_key = (try bundles.evalFromString(&f.c, "*p")).irtree.type_key;
    var point: [16]u8 = undefined;
    const x = try eval.types.cache.memberFromName(&f.c, point_key, "x");
    const y = try eval.types.cache.memberFromName(&f.c, point_key, "y");
    const weight = try eval.types.cache.memberFromName(&f.c, point_key, "weight");
    std.mem.writeInt(i32, point[@intCast(x.off)..][0..4], 1, .little);
    std.mem.writeInt(i32, point[@intCast(y.off)..][0..4], 2, .little);
    std.mem.writeInt(u64, point[@intCast(weight.off)..][0..8], @bitCast(@as(f64, 0.5)), .little);
    try p.poke(f.a(), s.heap, &point);
    try p.pokeInt(f.a(), u64, s.stack - 8, 77);
    try p.pokeInt(f.a(), u32, try s.globalAddr(&f, "counter"), 9);

    try s.expectType(&f, "s", "[]const u8");
    try s.expectType(&f, "p", "prog.Point *");
    try s.expectUint(&f, "s.len", 2);
    try s.expectUint(&f, "s.ptr", s.heap + 0x100);
    try s.expectUint(&f, "s.ptr[1]", 'i');
    try s.expectUint(&f, "*s.ptr", 'h');
    try s.expectInt(&f, "p.x + p.y", 3);
    try s.expectInt(&f, "p->y", 2);
    try s.expectFloat(&f, "p.weight", 0.5);
    try s.expectUint(&f, "extra", 77);
    try s.expectUint(&f, "counter", 9);
    try s.expectUint(&f, "extra + counter", 86);
}
