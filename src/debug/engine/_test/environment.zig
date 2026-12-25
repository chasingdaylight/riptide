//! A launched program's environment: the variables given to it are put over
//! the inherited ones, each there once (#699).

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;

test "engine: a program has the variables it is given, over those it inherits" {
    var h: harness.Harness = undefined;
    try h.init();
    defer h.deinit();
    const program = harness.environment_program;
    _ = try h.push(.{
        .kind = .launch,
        .cmd_line = &.{ program.exe, "RIPTIDE_A", "RIPTIDE_B", "systemroot", "RIPTIDE_NONE", "PATH" },
        .env = &.{ "RIPTIDE_A=two words", "RIPTIDE_B=a=b", "SystemRoot=C:\\elsewhere" },
        .no_window = true,
        .capture_output = true,
        .job = h.job.handle,
    });
    const ev = try h.run(&.{});
    try testing.expectEqual(engine.EventCause.@"error", ev.cause);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
    var out: std.ArrayList(u8) = .empty;
    // the reader may still have the last of it
    for (0..50) |_| {
        for (h.seen.items) |e| if (e.kind == .output) try out.appendSlice(h.arena(), e.string);
        if (std.mem.count(u8, out.items, "\n") >= 5) break;
        out.clearRetainingCapacity();
        try h.seen.appendSlice(h.arena(), try h.ctrl.waitEvents(h.arena(), 100_000));
    }
    var lines = std.mem.tokenizeAny(u8, out.items, "\r\n");
    for ([_][]const u8{ "[two words] 1", "[a=b] 1", "[C:\\elsewhere] 1", "[] 0" }) |want| {
        try testing.expectEqualStrings(want, lines.next() orelse "");
    }
    // inherited, whatever it is
    const path = lines.next() orelse "";
    try testing.expect(std.mem.endsWith(u8, path, "] 1") and path.len > "[] 1".len);
}
