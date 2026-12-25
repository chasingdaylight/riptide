//! The control thread attached to a program that runs already: stopped with
//! no thread named, run to a breakpoint, let go; let go too when the engine
//! ends while it runs; one launched and let go, which outlives the engine
//! (#612), and so its child (#628); one that cannot be attached to.

const std = @import("std");
const rstd = @import("rstd");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const waiter = @import("waiter.zig");

const testing = std.testing;
const kernel32 = rstd.win32.kernel32;
const Harness = harness.Harness;
const Waiter = waiter.Waiter;

fn processOf(h: *Harness) !engine.Handle {
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    var it = store.root.first;
    while (it) |e| : (it = e.next) if (e.kind == .process) return e.handle;
    return error.NoProcess;
}

fn pidOf(h: *Harness, process: engine.Handle) !u32 {
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    const e = store.fromHandle(process) orelse return error.NoProcess;
    return @intCast(e.os_id);
}

test "engine: attach to a program, a breakpoint in it, then detach, and it goes on" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const w: Waiter = try .start(testing.allocator, h.job);
    defer w.deinit();
    for (0..2) |_| {
        const at = try h.waitStopped(try h.push(.{ .kind = .attach, .os_id = w.pid }));
        try testing.expectEqual(engine.EventCause.finished, at.cause);
        try testing.expectEqual(w.pid, at.os_id);
        try testing.expect(at.entity.isZero());
        const p = try processOf(&h);

        const stop = try h.run(&.{.{ .file_path = try h.absolute(waiter.src), .line = try harness.markedLine(waiter.src, "tick_body"), .id = 4 }});
        try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
        try testing.expect(stop.parent.eql(p));
        const gone = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = p }));
        try testing.expectEqual(engine.EventCause.finished, gone.cause);
        try testing.expect(gone.entity.eql(p));
        try testing.expectError(error.NoProcess, processOf(&h));
    }
    try testing.expectEqual(@as(u32, 21), try w.end());
}

test "engine: its end lets go what it attached to while that runs, and kills what it launched" {
    var h: Harness = undefined;
    try h.init();
    const w: Waiter = try .start(testing.allocator, h.job);
    defer w.deinit();
    {
        errdefer h.deinit();
        _ = try h.waitStopped(try h.push(.{ .kind = .attach, .os_id = w.pid }));
        _ = try h.push(.{ .kind = .launch, .cmd_line = &.{waiter.exe}, .no_window = true, .job = h.job.handle });
        _ = try h.push(.{ .kind = .run });
        // both run
        while (h.countSeen(.started) == 0 or h.countSeen(.new_proc) < 2) {
            for (try h.ctrl.waitEvents(h.arena(), 5 * std.time.ns_per_s)) |e| try h.seen.append(h.arena(), e);
            if (h.timed_out.load(.acquire)) return error.Timeout;
        }
    }
    // the harness ends the job's programs only after the engine's end
    h.ctrl.deinit();
    const code = w.end();
    h.deinitRest();
    try testing.expectEqual(@as(u32, 21), try code);
}

test "engine: a program launched and let go goes on after the engine's end" {
    var h: Harness = undefined;
    try h.init();
    const w: Waiter = blk: {
        errdefer h.deinit();
        _ = try h.push(.{ .kind = .launch, .cmd_line = &.{waiter.exe}, .no_window = true, .job = h.job.handle });
        const stop = try h.run(&.{.{ .file_path = try h.absolute(waiter.src), .line = try harness.markedLine(waiter.src, "tick_body"), .id = 4 }});
        try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
        const p = try processOf(&h);
        const w: Waiter = try .open(try pidOf(&h, p));
        errdefer w.deinit();
        const gone = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = p }));
        try testing.expect(gone.entity.eql(p));
        break :blk w;
    };
    defer w.deinit();
    // the harness's own job, which it is in too, is closed after its end
    h.ctrl.deinit();
    const code = w.end();
    h.deinitRest();
    try testing.expectEqual(@as(u32, 21), try code);
}

/// The waiter in `job` that is not `not`, once it runs.
fn otherWaiter(h: *Harness, not: u32) !Waiter {
    for (0..1000) |_| {
        for (try h.job.processIds(h.arena())) |pid| {
            if (pid == not) continue;
            if (Waiter.open(pid)) |w| return w else |_| {}
        }
        kernel32.Sleep(10);
    }
    return error.NoWaiter;
}

test "engine: the child of a program launched, attached to and let go, goes on after the engine's end" {
    var h: Harness = undefined;
    try h.init();
    const parent: Waiter, const child: Waiter = blk: {
        errdefer h.deinit();
        _ = try h.push(.{ .kind = .launch, .cmd_line = &.{ waiter.exe, "child" }, .no_window = true, .job = h.job.handle });
        _ = try h.run(&.{.{ .file_path = try h.absolute(waiter.src), .line = try harness.markedLine(waiter.src, "tick_body"), .id = 4 }});
        const parent: Waiter = try .open(try pidOf(&h, try processOf(&h)));
        errdefer parent.deinit();
        const child = try otherWaiter(&h, parent.pid);
        errdefer child.deinit();
        const at = try h.waitStopped(try h.push(.{ .kind = .attach, .os_id = child.pid }));
        try testing.expectEqual(child.pid, at.os_id);
        const p = p: {
            const store = h.ctrl.lockEntities();
            defer h.ctrl.unlockEntities();
            var it = store.root.first;
            while (it) |e| : (it = e.next) if (e.kind == .process and e.os_id == child.pid) break :p e.handle;
            return error.NoProcess;
        };
        const gone = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = p }));
        try testing.expect(gone.entity.eql(p));
        for (h.seen.items) |e| try testing.expect(e.kind != .@"error");
        break :blk .{ parent, child };
    };
    defer parent.deinit();
    defer child.deinit();
    h.ctrl.deinit();
    const parent_ended = parent.ended(10_000);
    const code = child.end();
    h.deinitRest();
    try testing.expect(parent_ended);
    try testing.expectEqual(@as(u32, 21), try code);
}

test "engine: a process that is not there is said, with nothing left running" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const w: Waiter = try .start(testing.allocator, h.job);
    defer w.deinit();
    _ = try w.end();
    const at = try h.waitStopped(try h.push(.{ .kind = .attach, .os_id = w.pid, .path = "waiter.exe" }));
    try testing.expectEqual(@as(u64, 0), at.os_id);
    const text = for (try h.ctrl.popEvents(h.arena())) |e| {
        if (e.kind == .@"error") break e.string;
    } else for (h.seen.items) |e| {
        if (e.kind == .@"error") break e.string;
    } else return error.NoError;
    try testing.expect(std.mem.startsWith(u8, text, "There was an error attaching to waiter.exe: "));
}
