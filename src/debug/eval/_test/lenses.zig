//! Expansions and lenses: a struct's members, an enum's values, a
//! pointer's elements by range, `array`, `slice`, `rows`, `omit`,
//! `sequence`, type views, and the debug log, over the made-up process.
// cspell:ignore irtree

const std = @import("std");
const bins = @import("rstd_test_bins");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;
const s = @import("stopped.zig");

const testing = std.testing;
const core = eval.core;
const bundles = eval.bundles;
const expand = eval.types.expand;

/// The expansion of `text`: its rows' evaluations, `range` of them, or
/// all of them where `range` is null.
fn expansion(f: *Fixture, text: []const u8, range: ?core.Range) ![]core.Eval {
    const e = try bundles.evalFromString(&f.c, text);
    if (e.msgs.first) |m| std.debug.print("`{s}`: {s}\n", .{ text, m.text });
    const rule = try expand.ruleFromTypeKey(&f.c, e.irtree.type_key);
    const info = try rule.info(&f.c, f.a(), e, "");
    const r = range orelse core.Range{ .max = info.expr_count };
    const out = try f.a().alloc(core.Eval, @intCast(r.len()));
    @memset(out, .nil);
    try rule.range(&f.c, f.a(), info.user_data, e, "", r, out);
    return out;
}

fn count(f: *Fixture, text: []const u8) !u64 {
    const e = try bundles.evalFromString(&f.c, text);
    const rule = try expand.ruleFromTypeKey(&f.c, e.irtree.type_key);
    return (try rule.info(&f.c, f.a(), e, "")).expr_count;
}

fn valueOf(f: *Fixture, e: core.Eval) !core.Value {
    return (try bundles.valueEvalFromEval(&f.c, e)).value;
}

/// prog_scale stopped with `p` at a point {3, -4, 2.5} and an array of the
/// squares of 0 to 7 at `heap + 0x100`.
fn stopInScale(f: *Fixture, p: *Process, options: eval.scope.Options) !void {
    p.setReg("rbp", s.stack);
    try p.pokeInt(f.a(), u64, s.stack - 8, s.heap);
    var point: [16]u8 = undefined;
    std.mem.writeInt(i32, point[0..4], 3, .little);
    std.mem.writeInt(i32, point[4..8], -4, .little);
    std.mem.writeInt(u64, point[8..16], @bitCast(@as(f64, 2.5)), .little);
    try p.poke(f.a(), s.heap, &point);
    var squares: [4 * 8]u8 = undefined;
    for (0..8) |i| std.mem.writeInt(u32, squares[i * 4 ..][0..4], @intCast(i * i), .little);
    try p.poke(f.a(), s.heap + 0x100, &squares);
    try s.stopWith(f, p, try s.ipIn(f, "prog_scale"), options);
}

test "the default expansion: members, elements by range, enum values" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try stopInScale(&f, &p, .{});

    // a struct's members, through a pointer to it
    const members = try expansion(&f, "p", null);
    try testing.expectEqual(@as(usize, 3), members.len);
    try testing.expectEqual(@as(u32, 3), @as(u32, @truncate((try valueOf(&f, members[0])).int)));
    try testing.expectEqual(@as(f64, 2.5), (try valueOf(&f, members[2])).float64);
    try testing.expectEqual(core.ExprKind.member_access, members[1].expr.kind);

    // an array's elements, and a pointer's through `array`, by range
    try p.poke(f.a(), try s.globalAddr(&f, "prog_name"), "prog\x00");
    const name = try expansion(&f, "prog_name", null);
    try testing.expectEqual(@as(usize, 5), name.len);
    try testing.expectEqual(@as(u64, 'r'), (try valueOf(&f, name[1])).int);
    const squares = "array((unsigned int *)0x500100, 8)";
    const middle = try expansion(&f, squares, .{ .min = 3, .max = 6 });
    try testing.expectEqual(@as(usize, 3), middle.len);
    for (middle, 3..) |e, i| try testing.expectEqual(@as(u64, i * i), (try valueOf(&f, e)).int);
    // a huge array's row count, and one row at its far end, without the
    // others built
    const huge = "array((unsigned int *)0x500100, 1073741824)";
    try testing.expectEqual(@as(u64, 1 << 30), try count(&f, huge));
    const far = try expansion(&f, huge, .{ .min = (1 << 30) - 1, .max = 1 << 30 });
    try testing.expectEqual(@as(usize, 1), far.len);
    try testing.expectEqual(core.ExprKind.array_index, far[0].expr.kind);

    // an enum's values: `color_red` of `enum color` is `$.red`
    const vals = try expansion(&f, "(enum color)5", null);
    try testing.expectEqual(@as(usize, 3), vals.len);
    try testing.expectEqualStrings("red", vals[0].expr.first.next.string);
    try testing.expectEqual(@as(u64, 5), (try valueOf(&f, vals[1])).int);
    try testing.expectEqual(@as(u64, 6), (try valueOf(&f, vals[2])).int);
}

test "lenses: array, rows, omit, sequence, and a number lens" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try stopInScale(&f, &p, .{});

    const arr = try expansion(&f, "array((unsigned int *)0x500100, 8)", null);
    try testing.expectEqual(@as(usize, 8), arr.len);
    try testing.expectEqual(@as(u64, 49), (try valueOf(&f, arr[7])).int);
    try testing.expectEqual(@as(u64, 4), try count(&f, "array((unsigned int *)0x500100, 2 + 2)"));

    const rows = try expansion(&f, "rows(p, p->x, p->weight)", null);
    try testing.expectEqual(@as(usize, 2), rows.len);
    try testing.expectEqual(@as(u32, 3), @as(u32, @truncate((try valueOf(&f, rows[0])).int)));
    try testing.expectEqual(@as(f64, 2.5), (try valueOf(&f, rows[1])).float64);

    const kept = try expansion(&f, "omit(*p, y)", null);
    try testing.expectEqual(@as(usize, 2), kept.len);
    try testing.expectEqualStrings("x", kept[0].expr.first.next.string);
    try testing.expectEqualStrings("weight", kept[1].expr.first.next.string);

    const seq = try expansion(&f, "sequence(4)", null);
    try testing.expectEqual(@as(usize, 4), seq.len);
    try testing.expectEqual(@as(u64, 3), (try valueOf(&f, seq[3])).int);

    // a number lens leaves the value as it is, and passes to the members
    try s.expectInt(&f, "hex(p->x)", 3);
    const hexed = try bundles.evalFromString(&f.c, "hex(*p)");
    try testing.expectEqual(core.TypeKind.lens, eval.types.keys.kindFromKey(hexed.irtree.type_key));
    try s.expectInt(&f, "hex(*p).y", -4);
    try s.expectInt(&f, "raw(hex(p->x))", 3);
}

test "lenses: a Zig slice as the array it describes" {
    var f: Fixture = undefined;
    try f.init(bins.prog_zig_pdb, bins.prog_zig_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    // sliceLen's `s` at [rbp-48]: "hi"
    p.setReg("rbp", s.stack);
    var slice: [16]u8 = undefined;
    std.mem.writeInt(u64, slice[0..8], s.heap, .little);
    std.mem.writeInt(u64, slice[8..16], 2, .little);
    try p.poke(f.a(), s.stack - 48, &slice);
    try p.poke(f.a(), s.heap, "hi");
    try s.stop(&f, &p, try s.ipIn(&f, "sliceLen"));

    try testing.expectEqual(@as(u64, 2), try count(&f, "slice(s)"));
    try s.expectUint(&f, "slice(s)[1]", 'i');
    try s.expectUint(&f, "slice(s).len", 2);
    const elems = try expansion(&f, "slice(s)", null);
    try testing.expectEqual(@as(u64, 'h'), (try valueOf(&f, elems[0])).int);
}

test "type views apply to the types they match" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    const views = [_]eval.lenses.TypeView{.{ .pattern = "point", .expr = "y" }};
    try stopInScale(&f, &p, .{ .type_views = &views });
    try s.expectInt(&f, "*p", -4);
    try s.expectInt(&f, "raw(*p).x", 3);
}

test "the debug log: tokens, tree, type and IR" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try stopInScale(&f, &p, .{});
    const log = try eval.debug_log.fromExprString(&f.c, f.a(), "p->x + 1");
    try testing.expect(std.mem.startsWith(u8, log, "`p->x + 1`\n    tokens:\n"));
    try testing.expect(std.mem.find(u8, log, "LeafIdentifier (`p`)") != null);
    try testing.expect(std.mem.find(u8, log, "    type:\n        int32\n") != null);
    try testing.expect(std.mem.find(u8, log, "mem_read (4)") != null);
}
