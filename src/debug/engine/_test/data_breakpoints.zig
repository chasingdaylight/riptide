//! Data breakpoints (#695): the writes of a variable, in one thread and in
//! two, code the processor stops at, and what it cannot watch.

const std = @import("std");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Breakpoint = engine.Breakpoint;
const program = harness.conditions_program;
const written: Breakpoint = .{ .vaddr_expr = "con_total", .size = 4, .flags = .{ .break_on_write = true }, .id = 3 };

test "engine: a data breakpoint stops after each write, until it is taken out" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(program);
    for (0..4) |i| {
        const stop = try h.run(&.{written});
        try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
        try testing.expectEqual(3, stop.u64_code);
        try testing.expect(stop.bp_flags.break_on_write);
        try testing.expectEqual(@as(i32, @intCast(40 + 2 * i)), try h.globalInt(stop, "con_total"));
    }
    // a condition, on the value written
    var last = written;
    last.condition = "con_total > 56";
    const stop = try h.run(&.{last});
    try testing.expectEqual(58, try h.globalInt(stop, "con_total"));
    const end = try h.run(&.{});
    try testing.expectEqual(engine.EventCause.@"error", end.cause);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
}

test "engine: the processor stops before code runs, each time" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(program);
    const bp: Breakpoint = .{ .vaddr_expr = "con_add", .size = 4, .flags = .{ .break_on_execute = true }, .id = 1 };
    var filtered = bp;
    filtered.ignore_hits = 5;
    for ([_]Breakpoint{ bp, bp, filtered }, [_]i32{ 0, 40, 48 }) |b, total| {
        const stop = try h.run(&.{b});
        try testing.expectEqual(1, stop.u64_code);
        try testing.expectEqual(try h.procedureVaddr(stop.parent, stop.rip_vaddr, "con_add"), stop.rip_vaddr);
        try testing.expectEqual(total, try h.globalInt(stop, "con_total"));
    }
    _ = try h.run(&.{});
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
}

test "engine: a data breakpoint the processor cannot watch says why, once" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(program);
    var bps: [7]Breakpoint = undefined;
    // the program's code, which nothing writes
    for (bps[0..5], 0..) |*b, i| b.* = .{ .vaddr_expr = try h.arena().print("(char *)con_add + {d}", .{i}), .size = 1, .flags = .{ .break_on_write = true }, .id = i + 1 };
    bps[5] = .{ .vaddr_expr = "con_total", .size = 3, .flags = .{ .break_on_write = true }, .id = 6 };
    bps[6] = .{ .vaddr_expr = "cast(char *)(&con_total) + 1", .size = 4, .flags = .{ .break_on_write = true }, .id = 7 };
    _ = try h.run(&bps);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
    var out: std.ArrayList(u8) = .empty;
    for (h.seen.items) |e| if (e.kind == .output) try out.appendSlice(h.arena(), e.string);
    try testing.expectEqual(3, std.mem.countScalar(u8, out.items, '\n'));
    for ([_][]const u8{
        "Breakpoint 5 at (char *)con_add + 4 is not watched: the processor watches four places at once\n",
        "Breakpoint 6 at con_total is 3 bytes; the processor watches 1, 2, 4 or 8\n",
        "Breakpoint 7 at cast(char *)(&con_total) + 1 is at 0x",
    }) |want| try testing.expect(std.mem.find(u8, out.items, want) != null);
}

test "engine: a data breakpoint watches each thread" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(.{ .exe = build_options.two_writers_exe, .src = build_options.two_writers_src });
    var threads: [4]engine.Handle = undefined;
    for (&threads, 1..) |*t, i| {
        const stop = try h.run(&.{.{ .vaddr_expr = "two_value", .size = 4, .flags = .{ .break_on_write = true }, .id = 1 }});
        try testing.expectEqual(1, stop.u64_code);
        try testing.expectEqual(@as(i32, @intCast(i)), try h.globalInt(stop, "two_value"));
        t.* = stop.entity;
    }
    try testing.expect(threads[0].eql(threads[3]));
    try testing.expect(threads[1].eql(threads[2]) and !threads[0].eql(threads[1]));
    _ = try h.run(&.{});
    try testing.expectEqual(@as(?u64, 4), h.exitCode());
}

test "engine: a data breakpoint on a variable that shares its name, set at the launch" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(program);
    const bps = [_]Breakpoint{
        .{ .file_path = try h.absolute(program.src), .line = try harness.markedLine(program.src, "main_return"), .id = 1 },
        .{ .vaddr_expr = "con_shade", .size = 4, .flags = .{ .break_on_write = true }, .ignore_hits = 2, .id = 2 },
    };
    const stop = try h.run(&bps);
    try testing.expectEqual(2, stop.u64_code);
    try testing.expectEqual(2, try h.globalInt(stop, "con_shade"));
}
