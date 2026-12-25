//! Tests: a 32-bit program in RIPTIDE's own engine through the window's
//! frame: its locals and registers at two frames, and watches.

const std = @import("std");
const dbg_test = @import("debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const Session = @import("Session.zig");
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;

test "ide debugger: a 32-bit program's locals, registers and watches" {
    var s: Session = undefined;
    try s.init(engine_harness.x86_program, "inner_body");
    defer s.deinit();
    try s.stepUntil(dbg_test.stackFound);
    const d = &s.f.frame.debugger;
    for (d.stack.rows[0..4], [_][]const u8{ "deb_inner", "deb_middle", "deb_outer", "main" }) |r, name| try testing.expectEqualStrings(name, r.place.procedure);

    var rows = try s.rows(0, "query:locals", &.{}, &.{.{ "v", "3" }});
    try testing.expectEqualStrings("3", try Session.valueOf(rows, "v"));
    rows = try s.rows(1, "query:locals", &.{}, &.{.{ "v", "2" }});
    try testing.expectEqualStrings("2", try Session.valueOf(rows, "v"));

    const a = s.arena.allocator();
    const eip = try a.print("0x{x}", .{d.stack.rows[0].regs.rip});
    rows = try s.rows(0, "query:registers", &.{}, &.{.{ "reg:eip", eip }});
    try testing.expectEqualStrings(eip, try Session.valueOf(rows, "reg:eip"));
    for ([_][]const u8{ "reg:eax", "reg:esp", "reg:ebp", "reg:eflags" }) |n| try testing.expect(watch_rows.find(rows, n) != null);
    for ([_][]const u8{ "reg:rax", "reg:rip", "reg:r8", "reg:" }) |n| try testing.expect(watch_rows.find(rows, n) == null);

    // in the block's order
    try testing.expectEqualStrings("reg:eax", rows[0].expr);

    const watches = [_][]const u8{ "sizeof(&v)", "deb_tls", "v + 4", "(int)eip == (int)reg:eip" };
    rows = try s.rows(0, "query:watches", &watches, &.{ .{ "deb_tls", "5" }, .{ "v + 4", "7" } });
    try testing.expectEqualStrings("4", try Session.valueOf(rows, "sizeof(&v)"));
    try testing.expectEqualStrings("5", try Session.valueOf(rows, "deb_tls"));
    try testing.expectEqualStrings("7", try Session.valueOf(rows, "v + 4"));

    try s.kill();
}
