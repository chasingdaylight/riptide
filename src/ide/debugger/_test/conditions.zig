//! Breakpoints' conditions in the window: the hits counted, the status bar
//! when a condition has no value, and a log message in the Output view.

const std = @import("std");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const dbg_test = @import("debugger.zig");
const debugging = @import("../../../project/debugging.zig");
const margins = @import("../margins.zig");
const path_map_commands = @import("../path_map_commands.zig");
const Session = @import("Session.zig");
const Fixture = @import("../../_test/frame.zig").Fixture;

const testing = std.testing;

fn hits(s: *Session) !u64 {
    const p = &(s.f.frame.projects.current orelse return error.TestUnexpectedResult);
    return p.settings.debugging.breakpoints.items[0].hit_count;
}

test "ide conditions: a conditional breakpoint counts the hit it stops at" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "i == 7");
    defer s.deinit();
    try testing.expectEqual(@as(u64, 1), try hits(&s));
    const want = try s.arena.allocator().print("Stopped at a breakpoint at conditions.c:{d}", .{s.line});
    try testing.expectEqualStrings(want, s.f.frame.status);
    const rows = try s.rows(0, "query:locals", &.{}, &.{.{ "i", "7" }});
    try testing.expectEqualStrings("7", try Session.valueOf(rows, "i"));
    try s.kill();
}

test "ide conditions: the status bar says why a condition has no value" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "missing == 7");
    defer s.deinit();
    try testing.expectEqual(@as(u64, 1), try hits(&s));
    const want = try s.arena.allocator().print("Stopped at a breakpoint whose condition could not be evaluated (`missing` could not be found) at conditions.c:{d}", .{s.line});
    try testing.expectEqualStrings(want, s.f.frame.status);
    try s.kill();
}

test "ide conditions: a breakpoint with a log message writes to the Output view" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "i > 7");
    defer s.deinit();
    const io = testing.io;
    const p = &(s.f.frame.projects.current orelse return error.TestUnexpectedResult);
    try p.setEntryField(io, .breakpoint, 0, "log_message", "round {i}");
    try testing.expectEqual(1, try hits(&s));
    try s.f.frame.queue.push("run", .{});
    try s.stepUntil(ended);
    try testing.expectEqual(2, try hits(&s));
    try testing.expect(std.mem.find(u8, s.f.frame.debugger.output.items, "round 9\n") != null);
    // in the project's file, and no number refused
    try p.setEntryField(io, .breakpoint, 0, "ignore_hits", " 12 ");
    try p.setEntryField(io, .breakpoint, 0, "ignore_hits", "few");
    try testing.expectEqual(12, p.settings.debugging.breakpoints.items[0].ignore_hits);
    try p.reloadSettings(io);
    const b = p.settings.debugging.breakpoints.items[0];
    try testing.expectEqual(12, b.ignore_hits);
    try testing.expectEqualStrings("round {i}", b.log_message);
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active();
}

test "ide export names: the frame Windows starts a thread in" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "");
    defer s.deinit();
    // the frames are read on a worker
    try s.stepUntil(framesRead);
    const rows = s.f.frame.debugger.stack.rows;
    const at = rows[rows.len - 1].place;
    try testing.expect(std.ascii.startsWithIgnoreCase(at.module, "ntdll"));
    try testing.expect(std.mem.startsWith(u8, at.procedure, "RtlUserThreadStart+0x"));
    try s.kill();
}

fn framesRead(f: *Fixture) bool {
    return f.frame.debugger.stack.rows.len > 1;
}

test "ide conditions: Break When Value Changes, on a variable, a local and what cannot be watched" {
    var s: Session = undefined;
    try s.initWith(engine_harness.conditions_program, "loop_call", "i == 7");
    defer s.deinit();
    const f = &s.f.frame;
    const bps = &(f.projects.current orelse return error.TestUnexpectedResult).settings.debugging.breakpoints;
    // the frame's memory read, so that they evaluate
    _ = try s.rows(0, "query:locals", &.{}, &.{.{ "i", "7" }});
    for ([_][]const u8{ "con_total", "at.y", "&at", "rip" }) |e| {
        try f.queue.push("break_when_value_changes", .{ .string = e });
        try s.f.step();
    }
    try testing.expectEqualStrings("rip has no address to watch", f.status);
    try testing.expectEqual(3, bps.items.len);
    try testing.expectEqualStrings("con_total", bps.items[1].address);
    try testing.expectEqualStrings("", bps.items[1].label);
    // a local's address, since its name is another's in another frame
    try testing.expect(std.mem.startsWith(u8, bps.items[2].address, "0x"));
    try testing.expectEqualStrings("at.y", bps.items[2].label);
    for (bps.items[1..]) |b| try testing.expect(b.break_on_write and b.address_range_size == 4);

    try f.queue.push("run", .{});
    try s.stepUntil(atData);
    try testing.expect(std.mem.startsWith(u8, f.status, "Stopped at data breakpoint 2, after a write at conditions.c:"));
    try s.kill();
}

fn atData(f: *Fixture) bool {
    return std.mem.startsWith(u8, f.frame.status, "Stopped at data breakpoint");
}

test "ide path maps: a moved file's breakpoint stops there, and one without code is told apart" {
    var s: Session = undefined;
    try s.initMoved(engine_harness.conditions_program, "loop_call", "i > 5");
    defer s.deinit();
    const f = &s.f.frame;
    const a = s.arena.allocator();
    const stopped = f.debugger.stopped orelse return error.TestUnexpectedResult;
    const pl = stopped.place orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(try debugging.normalized(a, "", s.src), try debugging.normalized(a, "", pl.file));
    const p = &(f.projects.current orelse return error.TestUnexpectedResult);
    // of the same name, in a folder no map has
    const other = try p.pathOf(a, "other/conditions.c");
    _ = try p.toggleBreakpoint(testing.io, other, 3, 1);
    try testing.expect(!(try margins.marks(f, a, other))[0].unbound);
    try f.queue.push("run", .{});
    try s.stepUntil(hitTwice);
    const bps = p.settings.debugging.breakpoints.items;
    try testing.expectEqual(.yes, bps[0].bound);
    try testing.expectEqual(.no, bps[1].bound);
    try testing.expect((try margins.marks(f, a, other))[0].unbound);

    // the file it was built from is offered, and stays so after the program
    try testing.expectEqual(0, path_map_commands.offered(&bps[0]).len);
    try testing.expectEqual(1, path_map_commands.offered(&bps[1]).len);
    try s.kill();
    try s.stepUntil(ended);
    try testing.expect(!(try margins.marks(f, a, other))[0].unbound);
    f.user_path = try a.print("{s}/test.riptide_user", .{p.root});
    try f.queue.push("map_source_folder", .{ .string = "2" });
    try s.f.step();
    try testing.expect(f.lister.open);
    const rows = try path_map_commands.items(f, a);
    try testing.expectEqual(1, rows.len);
    try testing.expectEqualStrings("conditions.c", std.fs.path.basename(rows[0].name));
    try f.queue.push(rows[0].command, .{ .string = rows[0].string });
    try s.f.step();
    try testing.expectEqual(1, f.user_path_maps.list.items.len);
    try testing.expectEqual(0, path_map_commands.offered(&bps[1]).len);
    // it has code in the next run
    try f.queue.push("run", .{});
    try s.stepUntil(dbg_test.stoppedWithPlace);
    try testing.expectEqual(.yes, bps[1].bound);
    try s.kill();
}

fn hitTwice(f: *Fixture) bool {
    const p = &(f.frame.projects.current orelse return false);
    return p.settings.debugging.breakpoints.items[0].hit_count == 2 and dbg_test.stoppedWithPlace(f);
}
