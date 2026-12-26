//! Variables that optimized code keeps in parts: each part where it is, and
//! what is nowhere shown as that, by a PDB and by DWARF, in 64-bit and
//! 32-bit programs.

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const crash_dump = @import("crash_dump.zig");

const testing = std.testing;
const Harness = harness.Harness;

const programs = [_]harness.Program{ harness.parts_program, harness.parts_x86_program, harness.parts_dwarf_program, harness.parts_x86_dwarf_program };

const Case = struct { mark: []const u8, text: []const u8, want: [programs.len][]const u8 };

fn missing(comptime expr: []const u8) []const u8 {
    return "<" ++ expr ++ ": Not known here: the compiler kept it nowhere>";
}

fn placeless(comptime expr: []const u8) []const u8 {
    return "<" ++ expr ++ ": This has no address: it is not in memory>";
}

/// LLVM writes a variable that has a constant part into a PDB as one number,
/// and names one register for two parts it computes from it; neither is a
/// value to show.
const nowhere = "<n: Could not find location info for `n`>";

fn all(comptime text: []const u8) [programs.len][]const u8 {
    return @splat(text);
}

// a call may change its register, and nothing reads it after
const no_count = "<count + 1: Could not find location info for `count`>";
const no_slice = "<s.length: Could not find location info for `s`>";
const registers = "{4294967298, 3, [0, 0, 0, 0], 1.5}";
const constant = "{?, 5, [0, 0, 0, 0], 0.5}";
const cases = [_]Case{
    .{ .mark = "registers", .text = "{n}", .want = .{ nowhere, nowhere, registers, registers } },
    .{ .mark = "registers", .text = "{count + 1}", .want = .{ no_count, "4", no_count, "4" } },
    .{ .mark = "constant", .text = "{n}", .want = .{ nowhere, nowhere, constant, constant } },
    // a number of a PDB's that the variable may have elsewhere
    .{ .mark = "constant", .text = "{i}", .want = .{ "?!? 3 ?!?", "?!? 3 ?!?", "0", "0" } },
    .{ .mark = "slice", .text = "{s.length}", .want = .{ no_slice, no_slice, no_slice, "4" } },
    .{ .mark = "mixed", .text = "{n.first} {n.count + 1} {n.weight} {n}", .want = all(missing("n.first") ++ " 5 " ++ missing("n.weight") ++ " {?, 4, [0, 0, 0, 0], ?}") },
    .{ .mark = "mixed", .text = "{&n} {&n.count} {n.first ? 1 : 2.5}", .want = all(placeless("&n") ++ " " ++ placeless("&n.count") ++ " " ++ missing("n.first ? 1 : 2.5")) },
    .{ .mark = "wide", .text = "{wide} {n}", .want = all("30064771073 2") },
};

test "engine: a variable in parts" {
    var wrong: usize = 0;
    for (programs, 0..) |p, i| {
        for (cases) |x| {
            errdefer std.debug.print("{s} at {s}\n", .{ std.fs.path.basename(p.exe), x.mark });
            var h: Harness = undefined;
            try h.init();
            defer h.deinit();
            try h.launch(p);
            const stop = try h.run(&.{.{ .file_path = try h.absolute(p.src), .line = try harness.markedLine(p.src, x.mark) }});
            try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
            const got = try crash_dump.values(&h, stop, x.text);
            const line = std.mem.trimEnd(u8, got, "\n");
            if (std.mem.eql(u8, x.want[i], line)) continue;
            std.debug.print("{s} at {s}: `{s}`, not `{s}`\n", .{ std.fs.path.basename(p.exe), x.mark, line, x.want[i] });
            wrong += 1;
        }
    }
    try testing.expectEqual(0, wrong);
}
