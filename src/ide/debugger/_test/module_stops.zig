//! Breakpoints on a module in the window (#871): Add Breakpoint, what the
//! Breakpoints view and the status bar say, and the project's file.

const std = @import("std");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const dap_link = @import("../dap_link.zig");
const Session = @import("Session.zig");
const Fixture = @import("../../_test/frame.zig").Fixture;

const testing = std.testing;

fn atModule(f: *Fixture) bool {
    return std.mem.startsWith(u8, f.frame.status, "Stopped as a module was loaded: ");
}

fn ended(f: *Fixture) bool {
    return f.frame.debugger.processes == 0 and !f.frame.debugger.running;
}

test "ide module stops: a breakpoint on a module's load stops the launch and is kept" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "i == 7");
    defer s.deinit();
    const f = &s.f.frame;
    const p = &(f.projects.current orelse return error.TestUnexpectedResult);
    const bps = &p.settings.debugging.breakpoints;
    for ([_][]const u8{ "module: ", "module:KERNEL32.*", "module:KERNEL32.*" }, [_][]const u8{
        "module: and the name of a DLL is needed, as module:name*.dll",
        "Breakpoint at the load of KERNEL32.*",
        "A breakpoint is there already",
    }) |where, said| {
        try f.queue.push("add_breakpoint", .{ .string = where });
        try s.f.step();
        try testing.expectEqualStrings(said, f.status);
    }
    try testing.expectEqual(2, bps.items.len);
    try p.setEntryField(testing.io, .breakpoint, 1, "module_unload", "1");
    try p.reloadSettings(testing.io);
    try testing.expectEqualStrings("KERNEL32.*", bps.items[1].module);
    try testing.expect(bps.items[1].module_unload);
    try p.setEntryField(testing.io, .breakpoint, 1, "module_unload", "0");

    try s.kill();
    try s.stepUntil(ended);
    try f.queue.push("run", .{});
    try s.stepUntil(atModule);
    try testing.expect(std.ascii.startsWithIgnoreCase(f.status["Stopped as a module was loaded: ".len..], "kernel32.dll"));
    try testing.expectEqual(1, bps.items[1].hit_count);
    try s.kill();
}
