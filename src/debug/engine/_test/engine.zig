//! The control thread on the programs `zig build test` builds for it:
//! launching, breakpoints, running to the end and killing.
// cspell:ignore vaddr

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Program = harness.Program;
const c_program = harness.c_program;
const zig_program = harness.zig_program;
const markedLine = harness.markedLine;
const expectFileIs = harness.expectFileIs;

/// A breakpoint on the line marked `mark`, then a run to the program's end.
fn stopAtLineThenExit(p: Program, mark: []const u8, want_mark: []const u8) !void {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const line = try markedLine(p.src, mark);
    try h.launch(p);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(p.src), .line = line, .id = 7 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    try testing.expectEqual(@as(u64, 7), stop.u64_code);
    try testing.expect(!stop.entity.isZero() and !stop.parent.isZero());
    try testing.expectEqual(@as(usize, 1), h.countSeen(.new_proc));

    // the thread's RIP is in the code of the line wanted
    const at = try h.lineOf(stop.parent, stop.rip_vaddr);
    try expectFileIs(at.file, p.src);
    try testing.expectEqual(try markedLine(p.src, want_mark), at.line);
    {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const t = store.fromHandle(stop.entity) orelse return error.NoThread;
        try testing.expectEqual(engine.EntityKind.thread, t.kind);
        try testing.expect(t.parent == store.fromHandle(stop.parent));
    }

    // on to the end, with no breakpoints
    h.seen.clearRetainingCapacity();
    const end = try h.run(&.{});
    try testing.expectEqual(engine.EventCause.@"error", end.cause);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    try testing.expectEqual(@as(u64, 0), store.count(.process));
}

test "engine: a C program stops at a marked line, then runs to its end" {
    try stopAtLineThenExit(c_program, "inner_body", "inner_body");
}

test "engine: a Zig program stops at a marked line, then runs to its end" {
    try stopAtLineThenExit(zig_program, "inner_body", "inner_body");
}

test "engine: a breakpoint on a line with no code stops at the next line with some" {
    try stopAtLineThenExit(c_program, "main_no_code", "main_call");
    try stopAtLineThenExit(zig_program, "main_no_code", "main_call");
}

test "engine: a breakpoint on a function's name stops at its first line" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(c_program);
    const stop = try h.run(&.{.{ .vaddr_expr = "deb_middle", .id = 3 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    try testing.expectEqual(@as(u64, 3), stop.u64_code);
    const at = try h.lineOf(stop.parent, stop.rip_vaddr);
    try expectFileIs(at.file, c_program.src);
    // the procedure's first address is its opening line's, before its body
    try testing.expect(at.line < try markedLine(c_program.src, "middle_call"));
    try testing.expect(at.line + 3 > try markedLine(c_program.src, "middle_call"));

    // then an address: the first of the function it calls
    const inner = try h.procedureVaddr(stop.parent, stop.rip_vaddr, "deb_inner");
    const again = try h.run(&.{.{ .vaddr_expr = try h.arena().print("0x{x}", .{inner}), .id = 4 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, again.cause);
    try testing.expectEqual(@as(u64, 4), again.u64_code);
    try testing.expectEqual(inner, again.rip_vaddr);
    h.seen.clearRetainingCapacity();
    _ = try h.run(&.{});
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
}

test "engine: kill ends a program stopped at a breakpoint" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(zig_program);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(zig_program.src), .line = try markedLine(zig_program.src, "middle_call") }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    h.seen.clearRetainingCapacity();
    const killed = try h.waitStopped(try h.push(.{ .kind = .kill, .entity = stop.parent, .exit_code = 99 }));
    try testing.expectEqual(engine.EventCause.finished, killed.cause);
    try testing.expect(killed.entity.eql(stop.parent));
    try testing.expectEqual(@as(?u64, 99), h.exitCode());
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    try testing.expectEqual(@as(u64, 0), store.count(.process));
}
