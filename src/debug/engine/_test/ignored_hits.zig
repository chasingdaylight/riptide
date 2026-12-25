//! Breakpoints that let hits go by, and those with a log message, alone
//! and with a condition (#701), on the programs `zig build test` builds.

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Breakpoint = engine.Breakpoint;
const program = harness.conditions_program;

fn at(h: *Harness, mark: []const u8, bp: Breakpoint) !Breakpoint {
    var b = bp;
    b.file_path = try h.absolute(program.src);
    b.line = try harness.markedLine(program.src, mark);
    return b;
}

/// What the breakpoints said, and the number of the last hit of `id`.
fn said(h: *Harness, id: u64) !struct { text: []const u8, hits: u64 } {
    var out: std.ArrayList(u8) = .empty;
    var hits: u64 = 0;
    for (h.seen.items) |e| {
        if (e.kind == .output) try out.appendSlice(h.arena(), e.string);
        if (e.kind == .breakpoint_hit and e.u64_code == id) hits = e.hits;
    }
    return .{ .text = out.items, .hits = hits };
}

test "engine: a log message is written at each hit, and the program goes on" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(program);
    const ev = try h.run(&.{
        try at(&h, "loop_call", .{ .id = 1, .log_message = "i is { i }, y {at.y}", .condition = "i < 3" }),
        try at(&h, "loop_last", .{ .id = 2, .log_message = "{missing} {i", .ignore_hits = 9 }),
    });
    try testing.expectEqual(engine.EventCause.@"error", ev.cause);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
    const got = try said(&h, 1);
    try testing.expectEqualStrings(
        \\i is 0, y 40
        \\i is 1, y 40
        \\i is 2, y 40
        \\<missing: `missing` could not be found> {i
        \\
    , got.text);
    try testing.expectEqual(3, got.hits);
    try testing.expectEqual(10, (try said(&h, 2)).hits);
}

test "engine: a variable's value where a constant of another file has its name" {
    for ([_]harness.Program{ program, harness.conditions_dwarf_program }) |p| {
        errdefer std.debug.print("constant test: {s}\n", .{p.exe});
        var h: Harness = undefined;
        try h.init();
        defer h.deinit();
        try h.launch(p);
        _ = try h.run(&.{try at(&h, "loop_last", .{ .id = 1, .log_message = "{con_shade}", .condition = "con_shade > 6" })});
        try testing.expectEqual(@as(?u64, 13), h.exitCode());
        try testing.expectEqualStrings("7\n8\n", (try said(&h, 1)).text);
    }
}

test "engine: a breakpoint stops after the hits it ignores, those its condition lets" {
    const cases = [_]struct { condition: []const u8, i: []const u8, total: i32 }{
        .{ .condition = "", .i = "3", .total = 44 },
        .{ .condition = "i > 3", .i = "7", .total = 52 },
    };
    for (cases) |c| {
        errdefer std.debug.print("ignored hits test: `{s}`\n", .{c.condition});
        var h: Harness = undefined;
        try h.init();
        defer h.deinit();
        try h.launch(program);
        // with one that logs at the same place
        const bps = [_]Breakpoint{
            try at(&h, "loop_call", .{ .id = 1, .ignore_hits = 3, .condition = c.condition }),
            try at(&h, "loop_call", .{ .id = 2, .log_message = "{i}", .condition = try h.arena().print("i == {s}", .{c.i}) }),
        };
        const stop = try h.run(&bps);
        try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
        try testing.expectEqual(1, stop.u64_code);
        try testing.expectEqual(c.total, try h.globalInt(stop, "con_total"));
        const got = try said(&h, 1);
        try testing.expectEqual(4, got.hits);
        try testing.expectEqualStrings(try h.arena().print("{s}\n", .{c.i}), got.text);
        // counted on through the next run
        const next = try h.run(&bps);
        try testing.expectEqual(engine.EventCause.user_breakpoint, next.cause);
        try testing.expectEqual(5, (try said(&h, 1)).hits);
    }
}

test "engine: a condition with no value stops, whatever hits are ignored" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(program);
    const stop = try h.run(&.{try at(&h, "loop_call", .{ .id = 1, .ignore_hits = 5, .log_message = "x", .condition = "missing" })});
    try testing.expectEqual(1, stop.u64_code);
    try testing.expectEqualStrings("`missing` could not be found", stop.string);
}
