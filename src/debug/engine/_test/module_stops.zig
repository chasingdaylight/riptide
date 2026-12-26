//! Breakpoints on a module's load and its unload (#871), with the DLL
//! `exports.c` loads and frees.

const std = @import("std");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const Harness = harness.Harness;

fn launch(h: *Harness) !void {
    const dll = try h.arena().print("\"{s}\"", .{build_options.exports_dll});
    _ = try h.push(.{ .kind = .launch, .cmd_line = &.{ build_options.exports_exe, dll }, .no_window = true, .job = h.job.handle });
}

fn hitsOf(h: *Harness, id: u64) u64 {
    var hits: u64 = 0;
    for (h.seen.items) |e| {
        if (e.kind == .breakpoint_hit and e.u64_code == id) hits = e.hits;
    }
    return hits;
}

test "engine: a stop as a module is loaded, and one as it is unloaded" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try launch(&h);
    const src = build_options.exports_src;
    const bps = [_]engine.Breakpoint{
        .{ .module = "EXPORTS_*.dll", .id = 1 },
        .{ .module = "exports_dll.dll", .flags = .{ .module_unload = true }, .id = 2 },
        .{ .module = "exports_dll.dll", .id = 3, .log_message = "in" },
        .{ .module = "no such*", .id = 4 },
        // the DLL's own function is bound once it is there
        .{ .vaddr_expr = "exp_outer", .id = 5 },
        .{ .file_path = try h.absolute(src), .line = try harness.markedLine(src, "freed"), .id = 6 },
    };
    const in = try h.run(&bps);
    try testing.expectEqual(engine.EventCause.user_breakpoint, in.cause);
    try testing.expect(in.of_module and !in.bp_flags.module_unload and !in.entity.isZero());
    try testing.expectEqual(1, in.u64_code);
    try testing.expectEqualStrings("exports_dll.dll", in.string);
    try testing.expectEqual(1, hitsOf(&h, 3));
    try testing.expectEqual(0, hitsOf(&h, 4));

    const inside = try h.run(&bps);
    try testing.expectEqual(5, inside.u64_code);
    try testing.expect(!inside.of_module);

    const out = try h.run(&bps);
    try testing.expectEqual(2, out.u64_code);
    try testing.expect(out.of_module and out.bp_flags.module_unload);
    try testing.expectEqualStrings("exports_dll.dll", out.string);

    try testing.expectEqual(6, (try h.run(&bps)).u64_code);
    _ = try h.run(&bps);
    try testing.expectEqual(@as(?u64, 10), h.exitCode());
}

test "engine: a module's breakpoint with hits to ignore, a condition and at the program's end" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try launch(&h);
    const src = build_options.exports_src;
    const bps = [_]engine.Breakpoint{
        // the program's own module goes with its process, which is no stop
        .{ .module = "exports*.exe", .flags = .{ .module_unload = true }, .id = 1 },
        .{ .module = "exports_dll.dll", .id = 2, .ignore_hits = 1 },
        .{ .module = "exports_dll.dll", .id = 3, .condition = "1 == 2" },
        .{ .module = "exports_dll.dll", .id = 4, .condition = "missing_name" },
    };
    const stop = try h.run(&bps);
    try testing.expectEqual(4, stop.u64_code);
    try testing.expect(std.mem.startsWith(u8, stop.string, "exports_dll.dll, and the breakpoint's condition could not be evaluated (`missing_name`"));
    try testing.expectEqual(1, hitsOf(&h, 2));
    try testing.expectEqual(0, hitsOf(&h, 3));
    _ = try h.run(&.{ bps[0], .{ .file_path = try h.absolute(src), .line = 1, .id = 9, .flags = .{ .module_unload = true }, .module = "none.dll" } });
    try testing.expectEqual(@as(?u64, 10), h.exitCode());
    try testing.expectEqual(0, hitsOf(&h, 1));
}
