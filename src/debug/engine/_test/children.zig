//! Launched with `debug_subprocesses`: a breakpoint stops the program the
//! launched one started too, which let go outlives it and the engine, and
//! Kill All ends both.

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const waiter = @import("waiter.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Waiter = waiter.Waiter;

fn launch(h: *Harness) !void {
    _ = try h.push(.{ .kind = .launch, .cmd_line = &.{ waiter.exe, "child" }, .no_window = true, .debug_subprocesses = true, .job = h.job.handle });
}

fn pidOf(h: *Harness, process: engine.Handle) !u32 {
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    const e = store.fromHandle(process) orelse return error.NoProcess;
    return @intCast(e.os_id);
}

/// Runs to the breakpoint in the program and in the one it starts: their
/// processes, the launched one first.
fn runToBoth(h: *Harness) ![2]engine.Handle {
    const bp: engine.Breakpoint = .{ .file_path = try h.absolute(waiter.src), .line = try harness.markedLine(waiter.src, "tick_body"), .id = 4 };
    var stopped: [2]engine.Handle = .{ .zero, .zero };
    for (0..50) |_| {
        const stop = try h.run(&.{bp});
        try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
        const first = for (h.seen.items) |e| {
            if (e.kind == .new_proc) break e.entity;
        } else return error.NoProcess;
        stopped[if (stop.parent.eql(first)) 0 else 1] = stop.parent;
        if (!stopped[0].isZero() and !stopped[1].isZero()) return stopped;
    }
    return error.OneAloneStops;
}

test "engine: a program a launched one starts stops too, and let go outlives it" {
    var h: Harness = undefined;
    try h.init();
    const parent: Waiter, const child: Waiter = blk: {
        errdefer h.deinit();
        try launch(&h);
        const both = try runToBoth(&h);
        const parent: Waiter = try .open(try pidOf(&h, both[0]));
        errdefer parent.deinit();
        const child: Waiter = try .open(try pidOf(&h, both[1]));
        errdefer child.deinit();
        const gone = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = both[1] }));
        try testing.expect(gone.entity.eql(both[1]));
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
    try testing.expectEqual(21, try code);
}

test "engine: Kill All ends a launched program and the one it started" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try launch(&h);
    var waiters: [2]Waiter = undefined;
    for (try runToBoth(&h), 0..) |p, i| {
        errdefer for (waiters[0..i]) |w| w.deinit();
        waiters[i] = try .open(try pidOf(&h, p));
    }
    defer for (waiters) |w| w.deinit();
    _ = try h.waitStopped(try h.push(.{ .kind = .kill_all }));
    for (waiters) |w| try testing.expect(w.ended(10_000));
}
