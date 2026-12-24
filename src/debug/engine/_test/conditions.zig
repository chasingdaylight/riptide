//! Breakpoints' conditions and address expressions on the programs
//! `zig build test` builds. Few stops each: a quick run of them is what
//! an antivirus looks for.

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Program = harness.Program;
const Breakpoint = engine.Breakpoint;
const markedLine = harness.markedLine;
const pdb = harness.conditions_program;
const dwarf = harness.conditions_dwarf_program;

fn at(h: *Harness, p: Program, mark: []const u8, condition: []const u8, id: u64) !Breakpoint {
    return .{ .file_path = try h.absolute(p.src), .line = try markedLine(p.src, mark), .condition = condition, .id = id };
}

fn expectHit(h: *Harness, ev: engine.Event, p: Program, mark: []const u8, id: u64) !void {
    try testing.expectEqual(engine.EventCause.user_breakpoint, ev.cause);
    try testing.expectEqual(id, ev.u64_code);
    try testing.expectEqual(try markedLine(p.src, mark), (try h.lineOf(ev.parent, ev.rip_vaddr)).line);
}

fn expectEnd(h: *Harness, ev: engine.Event) !void {
    try testing.expectEqual(engine.EventCause.@"error", ev.cause);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
}

test "engine: a condition true once stops once, on a local, a member or a parameter" {
    const cases = [_]struct { p: Program, mark: []const u8, condition: []const u8, total: i32 = 52 }{
        .{ .p = pdb, .mark = "loop_call", .condition = "i == 7" },
        .{ .p = dwarf, .mark = "loop_call", .condition = "i == 7" },
        .{ .p = pdb, .mark = "loop_call", .condition = "at.x == 7 && at.y == 40" },
        .{ .p = pdb, .mark = "add_body", .condition = "p->x == 7" },
        .{ .p = dwarf, .mark = "add_body", .condition = "p->x == 7" },
        .{ .p = pdb, .mark = "loop_last", .condition = " con_total == 54 ", .total = 54 },
    };
    for (cases) |c| {
        errdefer std.debug.print("condition test: `{s}` at {s}\n", .{ c.condition, c.mark });
        var h: Harness = undefined;
        try h.init();
        defer h.deinit();
        try h.launch(c.p);
        const bps = [_]Breakpoint{try at(&h, c.p, c.mark, c.condition, 4)};
        const stop = try h.run(&bps);
        try expectHit(&h, stop, c.p, c.mark, 4);
        try testing.expectEqualStrings("", stop.string);
        // the seventh round is over, the eighth is not
        try testing.expectEqual(c.total, try h.globalInt(stop, "con_total"));
        try expectEnd(&h, try h.run(&bps));
    }
}

test "engine: a condition never true lets the program end" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(pdb);
    // a variable alone is its value, not its address: 0 the first time
    try expectEnd(&h, try h.run(&.{ try at(&h, pdb, "loop_call", "i == 70", 1), try at(&h, pdb, "add_body", "low > 9", 2) }));
}

test "engine: a condition that cannot be evaluated stops and says why" {
    const cases = [_][2][]const u8{
        .{ "missing == 1", "`missing` could not be found" },
        .{ "i +", "Missing right-hand-side of `+`" },
        .{ "i = 1", "`=` does not compare, `==` does" },
        .{ "*(int *)8 == 1", "Failed memory read" },
        .{ "at", "it is not a number" },
    };
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(pdb);
    for (cases) |c| {
        const stop = try h.run(&.{try at(&h, pdb, "loop_call", c[0], 3)});
        try expectHit(&h, stop, pdb, "loop_call", 3);
        try testing.expectEqualStrings(c[1], stop.string);
    }
}

test "engine: a false condition filters its own breakpoint alone" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(pdb);
    const both = [_]Breakpoint{ try at(&h, pdb, "loop_call", "i == 70", 1), try at(&h, pdb, "loop_call", "", 2) };
    try expectHit(&h, try h.run(&both), pdb, "loop_call", 2);
}

test "engine: a step over ends where it would, across breakpoints with false conditions" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(pdb);
    const stop = try h.run(&.{try at(&h, pdb, "loop_call", "", 1)});
    // in the function called, at the line stepped from and at the next
    const bps = [_]Breakpoint{ try at(&h, pdb, "add_body", "p->x == 70", 2), try at(&h, pdb, "loop_call", "0", 3), try at(&h, pdb, "loop_last", "i == 70", 4) };
    var free = stop;
    for ([_][]const u8{ "loop_last", "" }) |mark| {
        const next = try h.step(.step_over_line, free.entity, free.parent, &bps);
        try testing.expectEqual(engine.EventCause.finished, next.cause);
        if (mark.len != 0) {
            try testing.expectEqual(try markedLine(pdb.src, mark), (try h.lineOf(next.parent, next.rip_vaddr)).line);
            // at the line's first instruction, not past it
            try testing.expectEqual(try engine.resolve.vaddrFromFileLine(h.ctrl, h.arena(), next.parent, try h.absolute(pdb.src), try markedLine(pdb.src, mark)), next.rip_vaddr);
        }
        free = next;
    }
}

test "engine: a breakpoint on an address expression" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(pdb);
    const first = try h.run(&.{.{ .vaddr_expr = "con_add", .condition = "low == 2", .id = 5 }});
    try testing.expectEqual(@as(u64, 5), first.u64_code);
    const entry = try h.procedureVaddr(first.parent, first.rip_vaddr, "con_add");
    try testing.expectEqual(entry, first.rip_vaddr);
    // an expression, from the start of the next call
    const again = try h.run(&.{.{ .vaddr_expr = "(char *)con_add + 0", .id = 6 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, again.cause);
    try testing.expectEqual(@as(u64, 6), again.u64_code);
    try testing.expectEqual(entry, again.rip_vaddr);
    // one that names no address resolves nowhere
    try expectEnd(&h, try h.run(&.{.{ .vaddr_expr = "missing + 4", .id = 7 }}));
}

test "engine: conditions in Zig, on a register and on thread-local storage" {
    const cases = [_]struct { p: Program, condition: []const u8 }{
        .{ .p = harness.zig_program, .condition = "v == 3" },
        .{ .p = harness.c_program, .condition = "deb_tls == 5 && rip != 0 && v == 3" },
        .{ .p = harness.zig_dwarf_program, .condition = "v == 3" },
    };
    for (cases) |c| {
        errdefer std.debug.print("condition test: `{s}` in {s}\n", .{ c.condition, c.p.src });
        var h: Harness = undefined;
        try h.init();
        defer h.deinit();
        try h.launch(c.p);
        const stop = try h.run(&.{ try at(&h, c.p, "outer_call", "v == 70", 1), try at(&h, c.p, "inner_body", c.condition, 2) });
        try expectHit(&h, stop, c.p, "inner_body", 2);
        try testing.expectEqualStrings("", stop.string);
    }
}
