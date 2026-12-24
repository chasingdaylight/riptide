//! Tests: several targets through the fake debug adapter (#552), a session
//! each: a stop of one pauses the others, whose threads can be selected and
//! stepped; two that stop at once are shown one after the other; Halt, a
//! target launched beside another, Detach of one and Kill All of the rest.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const attach_commands = @import("../attach.zig");
const dap_test = @import("dap.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn sessions(f: *Fixture) usize {
    return f.frame.debugger.dap.members.items.len;
}

/// All sessions are stopped, one of them shown.
fn allStopped(f: *Fixture) bool {
    for (f.frame.debugger.dap.members.items) |m| if (m.session.state != .stopped or !m.session.framesReady()) return false;
    return dap_test.stopped(f);
}

fn allRun(f: *Fixture) bool {
    for (f.frame.debugger.dap.members.items) |m| if (m.session.state != .running) return false;
    return f.frame.debugger.running and f.frame.debugger.processes == sessions(f);
}

fn oneLeft(f: *Fixture) bool {
    return sessions(f) == 1 and f.frame.debugger.processes == 1;
}

fn oneLeftStopped(f: *Fixture) bool {
    return oneLeft(f) and dap_test.stopped(f);
}

fn count(f: *Fixture, schema: @FieldType(@import("../snapshot.zig").Entity, "schema")) usize {
    var n: usize = 0;
    for (f.frame.debugger.entities) |e| n += @intFromBool(e.schema == schema);
    return n;
}

test "ide debugger: through a debug adapter, a stop of one target pauses the other, whose thread is selected and stepped" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try dap_test.projectOf(&f, &tmp, a, &.{ "", "--runs" });
    const d = &f.frame.debugger;
    try f.frame.queue.push("run", .{});
    try dap_test.stepUntil(&f, allStopped);
    try testing.expectEqualStrings("Stopped at a breakpoint at main.c:12", f.frame.status);
    try testing.expect(!d.running);
    try testing.expectEqual(@as(u32, 2), d.processes);
    try testing.expectEqual(@as(usize, 2), count(&f, .process));
    try testing.expectEqual(@as(usize, 4), count(&f, .thread));
    const first = d.dap.members.items[0].session;
    const second = d.dap.members.items[1].session;
    try testing.expect((d.stopped orelse return error.TestUnexpectedResult).process.eql(first.processHandle()));

    // the other's thread, its call stack and values
    try d.selectThread(second.threadHandle(2), second.processHandle());
    for (0..1000) |_| {
        try f.step();
        if (d.stack.selectedRow()) |r| if (std.mem.eql(u8, r.place.procedure, "work")) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqual(second, d.dap.session);
    try testing.expectEqual(@as(u32, 10), d.stack.rows[0].place.line);
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    _ = try dap_test.rowsWhen(&f, a, &view, "query:locals", "y", "2");

    // it steps, and the first goes on with it, to its end
    try f.frame.queue.push("step_over", .{});
    try dap_test.stepUntil(&f, oneLeftStopped);
    try testing.expectEqual(@as(u32, 11), d.stack.rows[0].place.line);
    try f.frame.queue.push("run", .{});
    try dap_test.stepUntil(&f, allRun);
    try f.frame.queue.push("detach", .{});
    try dap_test.stepUntil(&f, dap_test.ended);
    try testing.expectEqualStrings("Detached", f.frame.status);
}

test "ide debugger: through a debug adapter, two targets that stop at once are shown one after the other" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try dap_test.projectOf(&f, &tmp, arena.allocator(), &.{ "", "" });
    const d = &f.frame.debugger;
    try f.frame.queue.push("run", .{});
    try dap_test.stepUntil(&f, allStopped);
    const one = (d.stopped orelse return error.TestUnexpectedResult).process;
    try f.frame.queue.push("run", .{});
    for (0..1000) |_| {
        try f.step();
        if (allStopped(&f)) if (d.stopped) |s| if (!s.process.eql(one)) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try testing.expectEqualStrings("Stopped at a breakpoint at main.c:12", f.frame.status);
    try testing.expectEqual(@as(u32, 2), d.processes);
    const p = if (f.frame.projects.current) |*pr| pr else return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 2), p.settings.debugging.breakpoints.items[0].hit_count);
    // both run to their ends
    try f.frame.queue.push("run", .{});
    try dap_test.stepUntil(&f, dap_test.ended);
    try testing.expectEqualStrings("The program exited with code 3", f.frame.status);
}

test "ide debugger: through a debug adapter, targets launched one by one, halted, one let go and the other killed" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try dap_test.projectOf(&f, &tmp, a, &.{ "--runs", "--runs" });
    const fr = &f.frame;
    const d = &fr.debugger;
    try fr.queue.push("launch_and_run", .{ .string = "1" });
    try dap_test.stepUntil(&f, oneRuns);
    try fr.queue.push("launch_and_run", .{ .string = "2" });
    try dap_test.stepUntil(&f, bothRun);
    // which one is asked for, by the program's name
    try fr.queue.push("detach", .{});
    try f.step();
    try testing.expectEqualStrings(attach_commands.debuggees_tag, fr.lister.filter_tag);
    const rows = try attach_commands.debuggeeItems(fr, a);
    try testing.expectEqual(@as(usize, 2), rows.len);
    try testing.expectEqualStrings("prog2.exe", rows[1].name);
    fr.lister.open = false;

    try fr.queue.push("halt", .{});
    try dap_test.stepUntil(&f, allStopped);
    try testing.expectEqualStrings("Halted at main.c:10", fr.status);
    // the one shown let go: the other's thread is shown
    const gone = (d.stopped orelse return error.TestUnexpectedResult).process;
    try fr.queue.push("detach", .{});
    try dap_test.stepUntil(&f, oneLeftStopped);
    try testing.expect(!(d.stopped orelse return error.TestUnexpectedResult).process.eql(gone));
    try testing.expectEqualStrings("Detached", fr.status);
    try fr.queue.push("kill_all", .{});
    try dap_test.stepUntil(&f, dap_test.ended);
}

fn oneRuns(f: *Fixture) bool {
    return sessions(f) == 1 and allRun(f);
}

fn bothRun(f: *Fixture) bool {
    return sessions(f) == 2 and allRun(f);
}
