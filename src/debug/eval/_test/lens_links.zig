//! The row after a container's elements that says what is missing (#914):
//! nodes in made-up memory, each a `point` whose first eight bytes are the
//! link and whose `weight` is the value.

const std = @import("std");
const bins = @import("rstd_test_bins");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;
const s = @import("stopped.zig");

const testing = std.testing;
const nodes: u64 = 0x600000;

/// Writes the links of nodes in a row; the value of node `i` is `i`.
fn poke(p: *Process, f: *Fixture, links: []const u64) !void {
    const bytes = try f.a().alloc(u8, links.len * 16);
    for (links, 0..) |to, i| {
        std.mem.writeInt(u64, bytes[i * 16 ..][0..8], to, .little);
        std.mem.writeInt(u64, bytes[i * 16 ..][8..16], @bitCast(@as(f64, @floatFromInt(i))), .little);
    }
    try p.poke(f.a(), nodes, bytes);
}

fn at(i: u64) u64 {
    return nodes + i * 16;
}

/// The last row of `text`: how many come before it, and its note.
fn expectLast(f: *Fixture, text: []const u8, before: u64, note: []const u8) !void {
    const e = try eval.bundles.evalFromString(&f.c, text);
    const rule = try eval.types.expand.ruleFromTypeKey(&f.c, e.irtree.type_key);
    const info = try rule.info(&f.c, f.a(), e, "");
    const n = before + @intFromBool(note.len != 0);
    try testing.expectEqual(n, info.expr_count);
    const out = try f.a().alloc(eval.core.Eval, @intCast(@min(n, 2)));
    @memset(out, .nil);
    try rule.range(&f.c, f.a(), info.user_data, e, "", .{ .min = n - out.len, .max = n }, out);
    try testing.expectEqualStrings(note, out[out.len - 1].note);
    if (note.len == 0 or out.len > 1) try testing.expectEqual(eval.core.ExprKind.array_index, out[0].expr.kind);
}

fn expectValue(f: *Fixture, text: []const u8, want: []const u8) !void {
    const e = try eval.bundles.evalFromString(&f.c, text);
    try testing.expectEqualStrings(want, try eval.viz.string_iter.valueStringFromEval(&f.c, f.a(), &.{}, e, 1024));
}

test "lens_links: what a list leaves out" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});

    try poke(&p, &f, &.{ at(1), at(2), 0 });
    try expectLast(&f, "links((struct point *)0x600000, x, weight, 3)", 3, "");
    try expectLast(&f, "links((struct point *)0x600000, x, weight)", 3, "");
    try expectLast(&f, "links((struct point *)0x600000, x, weight, 1234567)", 3, "3 of 1,234,567 shown: the links lead to no more");
    try expectValue(&f, "links((struct point *)0x600000, x, weight, 3)", "[0.0, 1.0, 2.0]");
    try expectValue(&f, "links((struct point *)0x600000, x, weight, 9)", "[0.0, 1.0, 2.0, ...]");
    try expectLast(&f, "links((struct point *)0, x, weight, 2)", 0, "0 of 2 shown: the links lead to no more");

    // a circle, a ring, and a link into nothing
    try poke(&p, &f, &.{ at(1), at(2), at(1) });
    try expectLast(&f, "links((struct point *)0x600000, x, weight, 5)", 3, "3 of 5 shown: the links lead back to one of them");
    try expectLast(&f, "links((struct point *)0x600000, x, weight)", 3, "3 shown: the links lead back to one of them");
    try poke(&p, &f, &.{ at(1), at(2), at(0) });
    try expectLast(&f, "links((struct point *)0x600000, x, weight, 5)", 3, "3 of 5 shown: the links lead back to the first");
    try expectLast(&f, "links((struct point *)0x600000, x, weight)", 3, "");
    try poke(&p, &f, &.{ at(1), 0x10 });
    try expectLast(&f, "links((struct point *)0x600000, x, weight, 5)", 3, "3 of 5 shown: the link to the next cannot be read");
}

test "lens_links: more nodes than are followed" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});

    var links: [20_000]u64 = undefined;
    for (&links, 1..) |*l, i| l.* = if (i < links.len) at(i) else 0;
    try poke(&p, &f, &links);
    try expectLast(&f, "links((struct point *)0x600000, x, weight, 20000)", 16_384, "16,384 of 20,000 shown");
    try expectLast(&f, "links((struct point *)0x600000, x, weight)", 16_384, "16,384 shown, and there are more");
    try expectLast(&f, "links((struct point *)0x600000, x, weight, 16384)", 16_384, "");
}

test "lens_links: what a tree leaves out" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});

    // `x` is the left link, `weight` the right one, and what a node holds
    const pairs = [_]u64{ at(1), at(2), 0, 0, 0, 0 };
    const bytes = try f.a().alloc(u8, @sizeOf(@TypeOf(pairs)));
    for (pairs, 0..) |v, i| std.mem.writeInt(u64, bytes[i * 8 ..][0..8], v, .little);
    try p.poke(f.a(), nodes, bytes);
    try expectLast(&f, "tree((struct point *)0x600000, x, weight, y, 3)", 3, "");
    try expectLast(&f, "tree((struct point *)0x600000, x, weight, y, 4)", 3, "3 of 4 shown: the links lead to no more");
    // the right node leads up again
    try p.pokeInt(f.a(), u64, at(2) + 8, at(0));
    try expectLast(&f, "tree((struct point *)0x600000, x, weight, y, 9)", 3, "3 of 9 shown: the links lead back to one of them");
}
