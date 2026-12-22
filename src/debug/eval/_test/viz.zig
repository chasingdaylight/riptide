//! The visualizer: the rows of an expanded struct and of an array by
//! range, the row count of a huge array without its rows built, the
//! expansion state of a view, and value strings (a pointer followed,
//! numbers in hex, enums, strings, symbols), over the made-up process.
// cspell:ignore vnum

const std = @import("std");
const bins = @import("rstd_test_bins");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;
const s = @import("stopped.zig");

const testing = std.testing;
const core = eval.core;
const bundles = eval.bundles;
const viz = eval.viz.core;
const View = eval.viz.View;
const blocks = eval.viz.blocks;
const coords = eval.viz.coords;
const rows_ = eval.viz.rows;
const string_iter = eval.viz.string_iter;

const no_rules: viz.ExpandRuleTable = .empty;
const read_only: viz.StringParams = .{ .flags = viz.StringFlag.read_only_display_rules };

/// The key of the root's row, which expanding the root expands.
fn rootRowKey() viz.Key {
    return viz.Key.make(viz.Key.root().hash(), 1);
}

/// The block tree of `text` with its root expanded, and its ranges.
const Tree = struct { tree: viz.BlockTree, ranges: viz.BlockRangeList };

fn expandedTree(f: *Fixture, view: *View, text: []const u8) !Tree {
    try view.setExpansion(viz.Key.root(), rootRowKey(), true);
    const e = try bundles.evalFromString(&f.c, text);
    const tree = try blocks.fromEval(&f.c, f.a(), &no_rules, view, "", e);
    return .{ .tree = tree, .ranges = try coords.rangeListFromTree(f.a(), f.a(), &tree) };
}

fn valueString(f: *Fixture, params: *const viz.StringParams, e: core.Eval) ![]const u8 {
    return string_iter.valueStringFromEval(&f.c, f.a(), params, e, 1024);
}

fn expectString(f: *Fixture, params: *const viz.StringParams, text: []const u8, want: []const u8) !void {
    const e = try bundles.evalFromString(&f.c, text);
    try testing.expectEqualStrings(want, try valueString(f, params, e));
}

/// `str` at `addr`, its zeros after it making 16 bytes: strings are read
/// 16 bytes at least.
fn pokeString(f: *Fixture, p: *Process, addr: u64, str: []const u8) !void {
    var buf: [16]u8 = @splat(0);
    @memcpy(buf[0..str.len], str);
    try p.poke(f.a(), addr, &buf);
}

test "the rows of an expanded struct, through a pointer to it" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});
    var view: View = .init(testing.allocator);
    defer view.deinit();

    // collapsed, the root is the only row
    const collapsed = try blocks.fromEval(&f.c, f.a(), &no_rules, &view, "", try bundles.evalFromString(&f.c, "p"));
    try testing.expectEqual(@as(u64, 1), collapsed.total_row_count);

    const t = try expandedTree(&f, &view, "p");
    try testing.expectEqual(@as(u64, 4), t.tree.total_row_count);
    try testing.expectEqual(@as(u64, 1), t.tree.root.first.depth());
    const list = try rows_.rowsFromNumRange(&f.c, f.a(), &view, &t.ranges, .{ .min = 1, .max = 4 });
    try testing.expectEqual(@as(usize, 4), list.rows.len);
    const want = [_][]const u8{ "0x500000", "3", "-4", "2.5" };
    for (list.rows, want) |r, w| try testing.expectEqualStrings(w, try valueString(&f, &.{}, r.row.eval));
    try testing.expectEqual(core.ExprKind.member_access, list.rows[2].row.eval.expr.kind);
    try testing.expect(!try rows_.rowIsExpandable(&f.c, &no_rules, &list.rows[0].row));
    try testing.expect(try rows_.rowIsEditable(&f.c, &list.rows[1].row));

    // the rows' keys and numbers agree
    for (1..5) |num| try testing.expectEqual(@as(u64, num), coords.numFromKey(&t.ranges, coords.keyFromNum(&t.ranges, num)));
    try testing.expect(coords.keyFromNum(&t.ranges, 1).eql(rootRowKey()));
}

test "an array's elements by range, and a huge array's row count" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});
    var view: View = .init(testing.allocator);
    defer view.deinit();

    // rows 4 to 6 are the elements 2 to 4: the squares 4, 9, 16
    const t = try expandedTree(&f, &view, "array((unsigned int *)0x500100, 8)");
    try testing.expectEqual(@as(u64, 9), t.tree.total_row_count);
    const middle = try rows_.rowsFromNumRange(&f.c, f.a(), &view, &t.ranges, .{ .min = 4, .max = 6 });
    try testing.expectEqual(@as(usize, 3), middle.rows.len);
    try testing.expectEqual(@as(u64, 3), middle.count_before_visual);
    for (middle.rows, 2..) |r, i| try testing.expectEqual(@as(u64, i * i), (try bundles.valueEvalFromEval(&f.c, r.row.eval)).value.int);
    const one = try rows_.rowFromNum(&f.c, f.a(), &view, &t.ranges, 9);
    try testing.expectEqualStrings("49", try valueString(&f, &.{}, one.eval));

    // a billion rows, counted without being made; the last ones made alone
    const huge = try expandedTree(&f, &view, "array((unsigned int *)0x500100, 1073741824)");
    try testing.expectEqual(@as(u64, 1 + (1 << 30)), huge.tree.total_row_count);
    const last = (1 << 30) + 1;
    const end = try rows_.rowsFromNumRange(&f.c, f.a(), &view, &huge.ranges, .{ .min = last - 1, .max = last });
    try testing.expectEqual(@as(usize, 2), end.rows.len);
    try testing.expectEqual(core.ExprKind.array_index, end.rows[1].row.eval.expr.kind);
    try testing.expectEqual(@as(u64, last), coords.numFromKey(&huge.ranges, end.rows[1].row.key));
}

test "a view's expansion state" {
    var view: View = .init(testing.allocator);
    defer view.deinit();
    const parent = rootRowKey();
    const a = viz.Key.make(parent.hash(), 3);
    const b = viz.Key.make(parent.hash(), 1);
    try view.setExpansion(viz.Key.root(), parent, true);
    try view.setExpansion(parent, a, true);
    try view.setExpansion(parent, b, true);
    try testing.expect(view.expansionFromKey(a) and view.expansionFromKey(b));

    // children are kept in the order of their IDs
    const node = view.expandNodeFromKey(parent) orelse return error.NoNode;
    const first = node.first orelse return error.NoChild;
    try testing.expect(first.key.eql(b));

    // a collapsed leaf is freed, and its node made again
    try view.setExpansion(parent, b, false);
    try testing.expect(!view.expansionFromKey(b) and view.expandNodeFromKey(b) == null);
    try view.setExpansion(parent, b, true);
    try testing.expect(view.expansionFromKey(b));

    // a collapsed node with children stays, collapsed
    try view.setExpansion(viz.Key.root(), parent, false);
    try testing.expect(!view.expansionFromKey(parent) and view.expandNodeFromKey(parent) != null);
}

test "value strings: a pointer followed, numbers in hex, enums, strings" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});
    try pokeString(&f, &p, try s.globalAddr(&f, "prog_name"), "prog");
    try pokeString(&f, &p, s.heap + 0x200, "hi there");

    // a pointer: its address; with read-only display rules, what it points at
    try expectString(&f, &.{}, "p", "0x500000");
    try expectString(&f, &read_only, "p", "0x500000 -> {3, -4, 2.5}");
    try expectString(&f, &.{}, "*p", "{3, -4, 2.5}");
    try expectString(&f, &.{ .flags = viz.StringFlag.read_only_display_rules | viz.StringFlag.disable_addresses }, "p", "{3, -4, 2.5}");

    // numbers in hex, by lens or by parameter
    try expectString(&f, &.{}, "hex(p->x)", "0x3");
    try expectString(&f, &.{}, "hex(*p)", "{0x3, -0x4, 2.5}");
    try expectString(&f, &.{ .radix = 16 }, "255", "0xff");
    try expectString(&f, &.{}, "bin(5)", "0b101");
    try expectString(&f, &.{}, "digits(hex(10), 4)", "0x000a");

    // enums by name, characters, booleans
    try expectString(&f, &.{}, "(enum color)5", "color.green");
    try expectString(&f, &read_only, "(enum color)6", "color.blue (6)");
    try expectString(&f, &.{}, "(enum color)9", "9");
    try expectString(&f, &read_only, "(char)65", "'A' (65)");
    try expectString(&f, &.{}, "1 == 1", "true");

    // strings: an array of characters, and a pointer to them
    try expectString(&f, &.{}, "prog_name", "\"prog\"");
    try expectString(&f, &read_only, "(char *)0x500200", "\"hi there\" (0x500200)");
    try expectString(&f, &.{}, "(char *)0x500200", "0x500200");
    try expectString(&f, &read_only, "array((char *)0x500200, 2)", "\"hi\" (0x500200)");

    // the cap cuts the string where a piece runs past it, as the reference does
    const e = try bundles.evalFromString(&f.c, "*p");
    try testing.expectEqualStrings("{3, -4...", try string_iter.valueStringFromEval(&f.c, f.a(), &.{}, e, 6));
}

test "value strings: a function's name at its address" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});
    const e = try bundles.evalFromString(&f.c, "&prog_add");
    const plain = try valueString(&f, &.{}, e);
    try testing.expectEqualStrings("prog_add", plain);
    const typed = try valueString(&f, &read_only, e);
    try testing.expectEqualStrings("int32 prog_add(int32, int32) (0x140001000)", typed);
}

test "a child expanded inside its parent's rows" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});
    var view: View = .init(testing.allocator);
    defer view.deinit();

    // rows `p` and `*p`, the first expanded: its members come before `*p`;
    // the lens is written as its rows
    try view.setExpansion(viz.Key.root(), rootRowKey(), true);
    try view.setExpansion(rootRowKey(), viz.Key.make(rootRowKey().hash(), 1), true);
    const t = try expandedTree(&f, &view, "rows(0, p, *p)");
    try testing.expectEqual(@as(u64, 6), t.tree.total_row_count);
    try testing.expectEqual(@as(usize, 4), t.ranges.items.len);
    const list = try rows_.rowsFromNumRange(&f.c, f.a(), &view, &t.ranges, .{ .min = 1, .max = 6 });
    const want = [_][]const u8{ "{0x500000, {3, -4, 2.5}}", "0x500000", "3", "-4", "2.5", "{3, -4, 2.5}" };
    try testing.expectEqual(want.len, list.rows.len);
    for (list.rows, want) |r, w| try testing.expectEqualStrings(w, try valueString(&f, &.{}, r.row.eval));
    try testing.expectEqual(@as(u64, 2), list.rows[3].row.block.depth());
}

/// A visualizer's rule: one item of four rows.
fn fourRows(c: *eval.Ctx, a: std.mem.Allocator, view: *View, filter: []const u8, expr: *core.Expr) core.Error!viz.ExpandInfo {
    _ = .{ c, a, view, filter, expr };
    return .{ .row_count = 4, .single_item = true };
}

test "a visualizer's rule: one item of several rows" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});
    var view: View = .init(testing.allocator);
    defer view.deinit();
    var rules: viz.ExpandRuleTable = .empty;
    try rules.push(f.a(), .{ .string = "text", .info = &fourRows });

    try view.setExpansion(viz.Key.root(), rootRowKey(), true);
    const e = try bundles.evalFromString(&f.c, "text(p)");
    try testing.expect(try eval.viz.type_info.evalIsExpandable(&f.c, &rules, e));
    const tree = try blocks.fromEval(&f.c, f.a(), &rules, &view, "", e);
    try testing.expectEqual(@as(u64, 5), tree.total_row_count);
    try testing.expectEqual(@as(u64, 2), tree.total_item_count);
    const ranges = try coords.rangeListFromTree(f.a(), f.a(), &tree);

    // its rows are one row, four high; visual rows 2 to 5 are row 2
    const list = try rows_.windowedFromBlockRanges(&f.c, f.a(), &view, &ranges, .{ .min = 1, .max = 6 });
    try testing.expectEqual(@as(usize, 2), list.rows.len);
    try testing.expectEqual(@as(u64, 4), list.rows[1].row.visual_size);
    try testing.expectEqual(@as(u64, 2), coords.numFromVnum(&ranges, 4));
    try testing.expectEqual(@as(u64, 2), coords.vnumFromNum(&ranges, 2));
    try testing.expectEqual(@as(u64, 6), coords.vnumFromNum(&ranges, 3));
}
