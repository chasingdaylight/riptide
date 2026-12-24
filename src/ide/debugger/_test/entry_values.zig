//! Tests: an optimized C program stopped where its functions used their
//! parameters' registers again: their values in Locals and Watch, from the
//! calls its DWARF describes (#622), or with a PDB inferred (#632).

const std = @import("std");
const dbg_test = @import("debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const commit_value = @import("../commit_value.zig");
const watch_rows = @import("../watch/text_rows.zig");
const watch_views = @import("../watch/views.zig");
const Session = @import("Session.zig");

const testing = std.testing;
const valueOf = Session.valueOf;

test "ide debugger entry values: parameters the function no longer has, from its callers' DWARF" {
    var s: Session = undefined;
    try s.init(engine_harness.entry_dwarf_program, "entry_stop");
    defer s.deinit();
    try s.stepUntil(dbg_test.stackFound);
    // `count` was only passed on by `ent_pass`
    const first = try s.rows(0, "query:locals", &.{}, &.{ .{ "count", "14" }, .{ "index", "5" } });
    try testing.expectEqualStrings("14", try valueOf(first, "count"));
    try testing.expectEqualStrings("5", try valueOf(first, "index"));
    const pass = try s.rows(1, "query:locals", &.{}, &.{ .{ "given", "14" }, .{ "index", "5" } });
    try testing.expectEqualStrings("14", try valueOf(pass, "given"));
    try testing.expectEqualStrings("5", try valueOf(pass, "index"));
    const members = try s.rows(0, "query:watches", &.{ "pair->a", "pair->b", "count + 1" }, &.{ .{ "pair->a", "3" }, .{ "pair->b", "4" }, .{ "count + 1", "15" } });
    try testing.expectEqualStrings("3", try valueOf(members, "pair->a"));
    try testing.expectEqualStrings("4", try valueOf(members, "pair->b"));
    try testing.expectEqualStrings("15", try valueOf(members, "count + 1"));
    try s.kill();
}

test "ide debugger entry values: with a PDB, inferred from the code and marked" {
    var s: Session = undefined;
    try s.init(engine_harness.entry_pdb_program, "entry_stop");
    defer s.deinit();
    try s.stepUntil(dbg_test.stackFound);
    const first = try s.rows(0, "query:locals", &.{}, &.{ .{ "count", "?!? 14 ?!?" }, .{ "index", "?!? 5 ?!?" } });
    try testing.expectEqualStrings("?!? 14 ?!?", try valueOf(first, "count"));
    try testing.expectEqualStrings("?!? 5 ?!?", try valueOf(first, "index"));
    const pair = try valueOf(first, "pair");
    try testing.expect(std.mem.startsWith(u8, pair, "?!? 0x") and std.mem.endsWith(u8, pair, " -> {3, 4} ?!?"));
    // so is what is found through one, and neither is written
    const watches = [_][]const u8{ "pair->a", "count + 1" };
    const members = try s.rows(0, "query:watches", &watches, &.{ .{ "pair->a", "?!? 3 ?!?" }, .{ "count + 1", "?!? 15 ?!?" } });
    try testing.expectEqualStrings("?!? 3 ?!?", try valueOf(members, "pair->a"));
    try testing.expectEqualStrings("?!? 15 ?!?", try valueOf(members, "count + 1"));
    {
        const ev = &s.f.frame.debugger.tables.evaluator;
        defer ev.release();
        ev.invalidate();
        const c = try ev.scope(0, watch_views.inputOf(&s.f.frame));
        const dst = try eval.bundles.evalFromString(c, "pair->a");
        try testing.expect(dst.inferred and dst.irtree.mode == .offset);
        try testing.expect(!try commit_value.commit(c, s.arena.allocator(), dst, "9"));
    }

    // off, there is none
    s.f.frame.infer_parameters = false;
    const off = try s.rows(0, "query:locals", &.{}, &.{});
    const count = watch_rows.find(off, "count") orelse return error.TestUnexpectedResult;
    try testing.expect(count.is_error);
    try s.kill();
}
