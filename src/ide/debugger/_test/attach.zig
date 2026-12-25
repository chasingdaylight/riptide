//! Tests: Attach through RIPTIDE's engine to a program that runs, its
//! thread selected and its call stack found; Run, and Halt selecting the
//! thread again; Detach while it runs, and it goes on; what the lister
//! shows of the processes; one that cannot be attached to said (#603).

const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const dbg_test = @import("debugger.zig");
const frame_test = @import("../../_test/frame.zig");
const attach = @import("../attach.zig");
const waiter = @import("../../../debug/engine/_test/waiter.zig");
const Engine = @import("../Engine.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;
const Waiter = waiter.Waiter;

fn stoppedWithStack(f: *Fixture) bool {
    const d = &f.frame.debugger;
    return !d.running and !d.attaching and d.stopped != null and d.stack.done and !d.place_pending and !d.place_new and !d.place_none;
}

fn running(f: *Fixture) bool {
    return f.frame.debugger.run_state;
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active() and !f.frame.debugger.detaching;
}

fn refused(f: *Fixture) bool {
    return ended(f) and std.mem.startsWith(u8, f.frame.status, "There was an error attaching to ");
}

fn listed(items: []const @import("../../../ui/__root__.zig").commands.Item, pid: []const u8) bool {
    for (items) |x| if (std.mem.eql(u8, x.string, pid)) return true;
    return false;
}

test "ide debugger: Attach selects a thread of the program, Halt too, and Detach lets it go on" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const job: Job = try .create();
    defer job.close();
    var dog: dbg_test.Watchdog = .{ .job = job };
    dog.thread = try std.Thread.spawn(.{}, dbg_test.Watchdog.watch, .{&dog});
    defer dog.end();
    const w: Waiter = try .start(testing.allocator, job);
    defer w.deinit();
    const pid = try a.print("{d}", .{w.pid});
    var woke: Io.Event = .unset;

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const fr = &f.frame;
    fr.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    fr.debugger.engine = try Engine.start(testing.allocator, io, .{
        .converter = &.{build_options.converter_exe},
        .rdis_dir = try a.print("{s}/rdis", .{root}),
        .job = job.handle,
        .launch_job = job.handle,
        .wake = dbg_test.wakeTest,
        .wake_ctx = &woke,
    });
    try fr.queue.push("open_project", .{ .string = root });
    try f.step();
    try testing.expect(attach.status(fr, .attach).enabled and !attach.status(fr, .detach).enabled);
    try testing.expect(listed(try attach.items(fr, a), pid));
    try testing.expect(!listed(try attach.items(fr, a), try a.print("{d}", .{std.os.windows.GetCurrentProcessId()})));

    try fr.queue.push("attach", .{ .string = pid });
    try dbg_test.stepUntil(&f, &woke, stoppedWithStack);
    try testing.expectEqual(1, fr.debugger.processes);
    try testing.expect(!listed(try attach.items(fr, a), pid) and listed(try attach.debuggeeItems(fr, a), pid));
    const main = for (fr.debugger.stack.rows) |r| {
        if (std.mem.eql(u8, r.place.procedure, "main")) break r;
    } else return error.TestUnexpectedResult;
    try testing.expect(std.ascii.endsWithIgnoreCase(main.place.file, "waiter.c"));
    const thread = (fr.debugger.stopped orelse return error.TestUnexpectedResult).thread;

    // run and halted: the same thread, its call stack found again
    try fr.queue.push("run", .{});
    try dbg_test.stepUntil(&f, &woke, running);
    try fr.queue.push("halt", .{});
    try dbg_test.stepUntil(&f, &woke, stoppedWithStack);
    try testing.expect((fr.debugger.stopped orelse return error.TestUnexpectedResult).thread.eql(thread));

    // let go while it runs
    try fr.queue.push("run", .{});
    try dbg_test.stepUntil(&f, &woke, running);
    try testing.expect(attach.status(fr, .detach).enabled);
    try fr.queue.push("detach", .{});
    try dbg_test.stepUntil(&f, &woke, ended);
    try testing.expectEqualStrings("Detached", fr.status);
    try testing.expectEqual(@as(u32, 21), try w.end());

    try fr.queue.push("attach", .{ .string = pid });
    try dbg_test.stepUntil(&f, &woke, refused);
    try testing.expect(fr.debugger.stopped == null);
}
