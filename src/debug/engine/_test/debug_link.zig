//! A program whose DWARF is in the file its `.gnu_debuglink` names (#865).

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const linked = @import("../../info/_test/linked.zig");

const testing = std.testing;
const Harness = harness.Harness;

test "engine: a breakpoint by the DWARF of the file a program names" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const io = testing.io;
    const whole = try std.Io.Dir.cwd().readFileAlloc(io, harness.dwarf5_program.exe, h.arena(), .unlimited);
    try h.tmp.dir.writeFile(io, .{ .sub_path = "prog.exe", .data = try linked.stripped(h.arena(), whole, "prog.debug") });
    try h.tmp.dir.createDirPath(io, ".debug");
    try h.tmp.dir.writeFile(io, .{ .sub_path = ".debug/prog.debug", .data = whole });
    const exe = try h.arena().print(".zig-cache/tmp/{s}/prog.exe", .{h.tmp.sub_path});
    try h.launch(.{ .exe = exe, .src = harness.dwarf5_program.src });
    const stop = try h.run(&.{.{ .vaddr_expr = "main", .id = 1 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    try testing.expectEqualStrings("main", try h.procedureName(stop.parent, stop.rip_vaddr));
    try harness.expectFileIs((try h.lineOf(stop.parent, stop.rip_vaddr)).file, harness.dwarf5_program.src);
}
