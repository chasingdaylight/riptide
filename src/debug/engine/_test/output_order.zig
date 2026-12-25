//! What a program writes to its pipe, its debug strings and a breakpoint's
//! log messages come in the order they were made (#427).

const std = @import("std");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;

test "engine: standard output, debug strings and log messages come in their order" {
    var h: harness.Harness = undefined;
    try h.init();
    defer h.deinit();
    const a = h.arena();
    _ = try h.push(.{ .kind = .launch, .cmd_line = &.{build_options.interleaved_exe}, .no_window = true, .capture_output = true, .job = h.job.handle });
    _ = try h.run(&.{.{ .vaddr_expr = "ord_round", .log_message = "log {ord_at}", .id = 1 }});
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
    var got: std.ArrayList(u8) = .empty;
    for (h.seen.items) |e| switch (e.kind) {
        .output, .debug_string => try got.appendSlice(a, e.string),
        // all of it is there by the program's end
        .end_proc => break,
        else => {},
    };
    var want: std.ArrayList(u8) = .empty;
    for (0..30) |i| try want.print(a, "out {d}\ndeb {d}\nerr {d}\nlog {d}\n", .{ i, i, i, i });
    const text = try std.mem.replaceOwned(u8, a, got.items, "\r\n", "\n");
    try testing.expectEqualStrings(want.items, text);
}
