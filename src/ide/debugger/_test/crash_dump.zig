//! Tests: a crash dump opened in the window, alone: the thread it names
//! selected, its line, its call stack, its locals and its registers as the
//! program had them; what runs or changes it refused; Detach and Kill All
//! close it; what is no dump said; and one written by the window (#704).

const std = @import("std");
const attach = @import("../attach.zig");
const availability = @import("../../availability.zig");
const Availability = @import("../../../ui/commands/Availability.zig");
const commit_value = @import("../commit_value.zig");
const crash_dump = @import("../crash_dump.zig");
const dbg_test = @import("debugger.zig");
const Debugger = @import("../Debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const exit_question = @import("../../exit_question.zig");
const frame_test = @import("../../_test/frame.zig");
const Session = @import("Session.zig");
const types = @import("../../../debug/engine/types.zig");
const watch_views = @import("../watch/views.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn closed(f: *Fixture) bool {
    return !f.frame.debugger.active();
}

fn opened(f: *Fixture) bool {
    const d = &f.frame.debugger;
    return d.dumps != 0 and !d.waiting() and d.onDump() and d.stack.done and !d.place_pending and !d.place_new and !d.place_none;
}

fn answered(f: *Fixture) bool {
    return !f.frame.debugger.waiting();
}

fn written(f: *Fixture) bool {
    return std.mem.startsWith(u8, f.frame.status, "Wrote ");
}

fn notWritten(f: *Fixture) bool {
    return std.mem.find(u8, f.frame.status, "could not be written") != null;
}

fn enabled(f: *Fixture, name: []const u8) bool {
    return Availability.of(availability.of(&f.frame), name).enabled;
}

fn expectRefused(f: *Fixture, command: []const u8, string: []const u8, why: []const u8) !void {
    try f.frame.queue.push(command, .{ .string = string });
    // the command, then what the debugger's next tick says of it
    try f.step();
    try f.step();
    try testing.expectEqualStrings(why, f.frame.status);
    try testing.expect(!f.frame.debugger.running and f.frame.debugger.onDump());
}

test "ide debugger: a crash dump opened is shown as its program was, and neither runs nor changes" {
    var s: Session = undefined;
    try s.init(engine_harness.c_program, "inner_body");
    defer s.deinit();
    const f = &s.f;
    const fr = &f.frame;
    const a = s.arena.allocator();
    try s.stepUntil(dbg_test.stackFound);
    const live = fr.debugger.stopped orelse return error.TestUnexpectedResult;
    const want = try s.rows(0, "query:locals", &.{}, &.{.{ "v", "3" }});
    try testing.expectEqualStrings("3", try Session.valueOf(want, "v"));
    const depth = fr.debugger.stack.rows.len;

    // written with no ending named, and never over a file
    const by_name = try a.print(".zig-cache/tmp/{s}/written", .{s.tmp.sub_path});
    try testing.expect(enabled(f, "write_crash_dump"));
    try fr.queue.push("write_crash_dump", .{ .string = by_name });
    try s.stepUntil(written);
    try testing.expectEqualStrings("Wrote the crash dump written.dmp", fr.status);
    try s.tmp.dir.access(testing.io, "written.dmp", .{});
    try fr.queue.push("write_crash_dump", .{ .string = by_name });
    try s.stepUntil(notWritten);
    try testing.expectEqualStrings("The crash dump written.dmp could not be written: a file of that name exists", fr.status);

    const path = try a.print(".zig-cache/tmp/{s}/program.dmp", .{s.tmp.sub_path});
    {
        const file = try s.tmp.dir.createFile(testing.io, "program.dmp", .{});
        defer file.close(testing.io);
        const e = &(fr.debugger.engine orelse return error.TestUnexpectedResult);
        try e.ctrl.machines.writeDump(live.process, file.handle, .{ .thread = live.thread, .exception = .{ .code = 0xc0000094, .address = live.vaddr } });
    }
    try s.kill();
    try s.stepUntil(closed);

    // as from the Files view
    try fr.queue.push("open", .{ .string = path });
    try s.stepUntil(opened);
    const d = &fr.debugger;
    try testing.expectEqual(1, d.processes);
    try testing.expectEqual(0, d.live());
    try testing.expect(std.mem.startsWith(u8, fr.status, "Stopped by an exception: 0xc0000094"));
    try testing.expect(std.mem.endsWith(u8, fr.status, try a.print("at debuggee.c:{d}", .{s.line})));
    try testing.expectEqual(live.vaddr, (d.stopped orelse return error.TestUnexpectedResult).vaddr);
    try testing.expectEqual(depth, d.stack.rows.len);
    try testing.expectEqualStrings("deb_inner", d.stack.rows[0].place.procedure);
    try testing.expectEqualStrings("3", try Session.valueOf(try s.rows(0, "query:locals", &.{}, &.{.{ "v", "3" }}), "v"));
    const watches = [_][]const u8{ "deb_tls", "v + 1", "rip == 0" };
    const seen = try s.rows(0, "query:watches", &watches, &.{ .{ "deb_tls", "5" }, .{ "v + 1", "4" } });
    try testing.expectEqualStrings("5", try Session.valueOf(seen, "deb_tls"));
    try testing.expectEqualStrings("4", try Session.valueOf(seen, "v + 1"));
    d.stack.selected = 0;

    // nothing in it changes
    {
        const ev = &d.tables.evaluator;
        defer ev.release();
        ev.invalidate();
        const c = try ev.scope(0, watch_views.inputOf(fr));
        for ([_][]const u8{ "v", "rax" }) |expr| {
            const dst = try eval.bundles.evalFromString(c, expr);
            try testing.expect(!try commit_value.commit(c, a, dst, "9"));
        }
    }
    // nothing of it runs
    const at = try a.print("{s}:{d}", .{ s.src, s.line });
    try expectRefused(f, "run", "", "Cannot run with only dump file threads.");
    try expectRefused(f, "return_from_frame", "", "Cannot write register values to dump file threads.");
    try expectRefused(f, "restart_frame", "", "Cannot write register values to dump file threads.");
    for ([_][]const u8{ "step_into", "step_into_function", "step_over", "step_out", "step_over_inst" }) |name| try expectRefused(f, name, "", "Cannot step a thread from a dump file.");
    try expectRefused(f, "run_to_line", at, "Cannot run a thread from a dump file.");
    try expectRefused(f, "set_next_statement", at, "Cannot write register values to dump file threads.");
    try testing.expect(!enabled(f, "break_when_value_changes") and !enabled(f, "write_crash_dump") and !enabled(f, "halt"));
    try testing.expect(enabled(f, "open_crash_dump") and enabled(f, "kill_all"));
    try testing.expect(!enabled(f, "open_crash_dump_in_engine"));
    // nor is it a program to be asked about
    try testing.expect(exit_question.mayClose(fr));

    // open already, and then a second one, each named by its file
    try fr.queue.push("open_crash_dump", .{ .string = path });
    try f.step();
    try testing.expectEqualStrings("The crash dump program.dmp is open already", fr.status);
    try testing.expect(!d.waiting());
    const first = (d.stopped orelse return error.TestUnexpectedResult).process;
    try s.tmp.dir.copyFile("program.dmp", s.tmp.dir, "second.dmp", testing.io, .{});
    try fr.queue.push("open_crash_dump", .{ .string = try a.print(".zig-cache/tmp/{s}/second.dmp", .{s.tmp.sub_path}) });
    try s.stepUntil(opened);
    try testing.expectEqual(2, d.dumps);
    try testing.expect(!(d.stopped orelse return error.TestUnexpectedResult).process.eql(first));
    try fr.queue.push("open_crash_dump", .{ .string = path });
    try s.stepUntil(opened);
    try testing.expect((d.stopped orelse return error.TestUnexpectedResult).process.eql(first));
    const items = try attach.debuggeeItems(fr, a);
    try testing.expectEqual(2, items.len);
    try testing.expectEqualStrings("program.dmp", items[0].name);
    try fr.queue.push("detach", .{ .string = items[0].string });
    for (0..50) |_| {
        try s.stepUntil(answered);
        if (fr.debugger.dumps == 1) break;
        try std.testing.io.sleep(.fromMilliseconds(100), .awake);
    }
    try testing.expectEqual(1, fr.debugger.dumps);
    try fr.queue.push("kill_all", .{});
    try s.stepUntil(closed);
    try testing.expectEqualStrings("Closed the crash dump", fr.status);
    try testing.expect(fr.debugger.stopped == null and fr.debugger.dumps == 0);

    // what is no dump
    try fr.queue.push("open_crash_dump", .{ .string = try a.print(".zig-cache/tmp/{s}/none.dmp", .{s.tmp.sub_path}) });
    try f.step();
    try s.stepUntil(closed);
    try testing.expect(std.mem.startsWith(u8, fr.status, "The crash dump none.dmp could not be opened"));
}

test "ide debugger: Open Crash Dump asks for the file, and there is none without an engine" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    try testing.expect(!enabled(&f, "open_crash_dump"));
    try f.frame.queue.push("open_crash_dump", .{ .string = "a.dmp" });
    try f.step();
    try testing.expectEqualStrings("The debugger is not there", f.frame.status);
    try testing.expect(crash_dump.isDumpFile("C:/a/B.DMP") and crash_dump.isDumpFile("b.mdmp") and !crash_dump.isDumpFile("dmp"));
}

test "ide debugger: commands wait for a crash dump, a target may be started beside it" {
    var d: Debugger = .init(testing.allocator);
    defer d.deinit();
    const process = types.dumpHandle(1);
    const targets = [_]@import("../../../project/debugging.zig").Target{.{ .executable = "C:/p/app.exe" }};
    const in: Debugger.Inputs = .{ .targets = &targets, .folder = "C:/p" };
    try d.openCrashDump("C:/p/a.dmp");
    try testing.expect(d.active() and d.waiting() and d.live() == 0);
    d.msgs.clearRetainingCapacity();
    try d.push(.launch_and_run);
    try d.tick(in);
    try testing.expectEqual(0, d.msgs.items.len);
    try d.apply(&.{
        .{ .kind = .new_proc, .entity = process },
        .{ .kind = .stopped, .cause = .finished, .msg_id = d.dump_id, .entity = types.dumpHandle(2), .parent = process },
    });
    try testing.expect(!d.waiting() and d.dumps == 1 and d.live() == 0 and d.onDump());
    try d.tick(in);
    try testing.expectEqual(2, d.msgs.items.len);
    try d.apply(&.{ .{ .kind = .new_proc, .entity = .{ .index = 1, .gen = 1 } }, .{ .kind = .end_proc, .entity = process } });
    try testing.expect(d.dumps == 0 and d.live() == 1);
}
