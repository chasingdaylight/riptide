//! A target behind a gdb server (#820): a guest of two processors
//! (`guest.zig`, `guest.c`) with its code where a kernel is, debugged over a
//! connection on 127.0.0.1.

// cspell:ignore gdbremote

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const Guest = @import("guest.zig").Guest;

const testing = std.testing;
const artifact = rstd.artifact;
const Harness = harness.Harness;
const Cause = engine.EventCause;

const elf = build_options.guest_elf;
const src = build_options.guest_src;

const Session = struct {
    h: Harness = undefined,
    guest: *Guest = undefined,

    fn begin(s: *Session, offset: u64) !void {
        try s.h.init();
        errdefer s.h.deinit();
        s.guest = try Guest.start(testing.allocator, testing.io, elf, offset, 0);
        _ = try s.h.push(.{ .kind = .connect, .gdb = s.guest.where(), .cmd_line = &.{elf}, .load_offset = offset });
    }

    /// The engine ends, which lets the guest go.
    fn end(s: *Session) !void {
        s.h.deinit();
        _ = try s.guest.finish();
    }

    fn bp(s: *Session, mark: []const u8) !engine.Breakpoint {
        return .{ .file_path = try s.h.absolute(src), .line = try harness.markedLine(src, mark), .id = 1 };
    }

    /// Runs, and is back once it does.
    fn go(s: *Session) !engine.MsgId {
        const id = try s.h.push(.{ .kind = .run });
        while (true) for (try s.h.ctrl.waitEvents(s.h.arena(), harness.deadline_ms * std.time.ns_per_ms)) |e| {
            if (e.kind == .started) return id;
        };
    }

    /// The thread that `thread` is not.
    fn other(s: *Session, thread: engine.Handle) !engine.Handle {
        const store = s.h.ctrl.lockEntities();
        defer s.h.ctrl.unlockEntities();
        for (try store.ofKind(s.h.arena(), .thread)) |t| if (!t.handle.eql(thread)) return t.handle;
        return error.NoThread;
    }

    fn expectAt(s: *Session, stop: engine.Event, cause: Cause, mark: []const u8) !void {
        try testing.expectEqual(cause, stop.cause);
        try testing.expectEqual(try harness.markedLine(src, mark), (try s.h.lineOf(stop.parent, stop.rip_vaddr)).line);
    }
};

test "engine remote: a guest is run into, its stack, names and memory shown" {
    var s: Session = .{};
    try s.begin(0);
    const h = &s.h;
    var ended = false;
    defer if (!ended) s.end() catch {};
    const first = try h.waitStopped(try h.push(.{ .kind = .run, .run_flags = .{ .stop_on_entry_point = true } }));
    try testing.expectEqual(Cause.entry_point, first.cause);
    try testing.expect(engine.isRemote(first.entity));
    try testing.expectEqual(2, h.countSeen(.new_thread));

    const stop = try h.run(&.{try s.bp("add_ticks")});
    try s.expectAt(stop, .user_breakpoint, "add_ticks");
    try testing.expectEqual(5, try h.globalInt(stop, "guest_ticks"));

    var access: artifact.Access = .init(testing.allocator);
    defer if (!ended) access.close(testing.io);
    const cs = try engine.call_stack.fromThread(h.ctrl, &access, stop.entity, true, true, h.ctrl.cache.nowUs() + harness.deadline_ms * 1000);
    const names = [_][]const u8{ "guest_add", "guest_run", "guest_main" };
    // and `_start`, which nothing called
    try testing.expectEqual(names.len + 1, cs.concrete.len);
    for (names, 0..) |name, i| {
        const rip = cs.frames[cs.concrete[i]].regs.rip;
        try testing.expectEqualStrings(name, try h.procedureName(stop.parent, if (i == 0) rip else rip - 1));
    }

    // the other processor's, which nothing called either
    const idle = try s.other(stop.entity);
    const alone = try engine.call_stack.fromThread(h.ctrl, &access, idle, true, true, h.ctrl.cache.nowUs() + harness.deadline_ms * 1000);
    try testing.expectEqual(1, alone.concrete.len);
    try testing.expectEqualStrings("guest_idle", try h.procedureName(stop.parent, alone.frames[0].regs.rip));

    // the trap put there is not shown, and what is written stays under it
    var byte: [1]u8 = undefined;
    try testing.expectEqual(1, h.ctrl.read(stop.parent, stop.rip_vaddr, &byte));
    try testing.expect(byte[0] != 0xcc);
    const at = try h.globalVaddr(stop, "guest_ticks");
    try testing.expect(h.ctrl.processWrite(stop.parent, at, &.{ 50, 0, 0, 0 }));
    try testing.expectEqual(50, try h.globalInt(stop, "guest_ticks"));
    var got: [4]u8 = undefined;
    try testing.expect(try engine.memory.read(h.ctrl, stop.parent, at, &got, null, h.ctrl.cache.nowUs() + harness.deadline_ms * 1000));
    try testing.expectEqual(50, got[0]);
    try testing.expectEqual(null, h.ctrl.nextReadable(stop.parent, 0xffff_ffff_f000_0000));
    var regs = try h.ctrl.regBlock(stop.entity);
    regs.r15 = 0x1234;
    try testing.expect(try h.ctrl.threadWriteRegs(stop.entity, &regs));
    try testing.expectEqual(0x1234, (try h.ctrl.regBlock(stop.entity)).r15);

    // one cannot be written of it, nor a program started beside it
    _ = try h.waitKind(try h.push(.{ .kind = .write_crash_dump, .entity = stop.entity, .parent = stop.parent, .path = "none.dmp" }), .@"error");
    _ = try h.waitKind(try h.push(.{ .kind = .launch, .cmd_line = &.{harness.c_program.exe}, .no_window = true, .job = h.job.handle }), .@"error");
    _ = try h.waitKind(try h.push(.{ .kind = .connect, .gdb = s.guest.where(), .cmd_line = &.{elf} }), .@"error");

    ended = true;
    access.close(testing.io);
    s.h.deinit();
    try testing.expectEqual(.detached, try s.guest.finish());
}

test "engine remote: steps, conditions and data breakpoints" {
    var s: Session = .{};
    // as a kernel that is not where it was linked
    try s.begin(0x20_0000);
    defer s.end() catch {};
    const h = &s.h;
    var stop = try h.run(&.{try s.bp("run_call")});
    try s.expectAt(stop, .user_breakpoint, "run_call");
    stop = try h.step(.step_into_line, stop.entity, stop.parent, &.{});
    try s.expectAt(stop, .finished, "add_open");
    stop = try h.step(.step_over_line, stop.entity, stop.parent, &.{});
    try s.expectAt(stop, .finished, "add_sum");
    stop = try h.step(.step_over_line, stop.entity, stop.parent, &.{try s.bp("add_sum")});
    try s.expectAt(stop, .finished, "add_ticks");
    stop = try h.step(.step_out, stop.entity, stop.parent, &.{});
    try s.expectAt(stop, .finished, "run_call");
    stop = try h.step(.step_over_line, stop.entity, stop.parent, &.{});
    try s.expectAt(stop, .finished, "run_after");
    const before = stop.rip_vaddr;
    stop = try h.waitStopped(try h.push(.{ .kind = .single_step, .entity = stop.entity, .parent = stop.parent }));
    try testing.expectEqual(Cause.finished, stop.cause);
    try testing.expect(stop.rip_vaddr != before);

    var when = try s.bp("add_ticks");
    when.condition = "a == 3 && guest_ticks > 20";
    stop = try h.run(&.{when});
    try s.expectAt(stop, .user_breakpoint, "add_ticks");
    try testing.expectEqual(22, try h.globalInt(stop, "guest_ticks"));

    const written: engine.Breakpoint = .{ .vaddr_expr = "guest_rounds", .size = 4, .flags = .{ .break_on_write = true }, .id = 7 };
    const rounds = try h.globalInt(stop, "guest_rounds");
    for (1..3) |i| {
        stop = try h.run(&.{ written, .{ .vaddr_expr = "guest_idle", .id = 2, .condition = "0" } });
        try testing.expectEqual(Cause.user_breakpoint, stop.cause);
        try testing.expectEqual(7, stop.u64_code);
        try testing.expectEqual(rounds + 7 * @as(i32, @intCast(i)), try h.globalInt(stop, "guest_rounds"));
    }
    const code: engine.Breakpoint = .{ .vaddr_expr = "guest_add", .size = 1, .flags = .{ .break_on_execute = true }, .id = 9 };
    stop = try h.run(&.{code});
    try testing.expectEqual(9, stop.u64_code);
    try testing.expectEqual(try h.procedureVaddr(stop.parent, stop.rip_vaddr, "guest_add"), stop.rip_vaddr);
}

test "engine remote: the traps stay between runs, and a frozen processor stands still" {
    var s: Session = .{};
    try s.begin(0);
    defer s.end() catch {};
    const h = &s.h;
    const here = try s.bp("main_call");
    var stop = try h.run(&.{ here, .{ .vaddr_expr = "_start", .id = 2 }, .{ .vaddr_expr = "guest_run", .id = 3, .condition = "0" } });
    // the entry point, where it stood
    try testing.expectEqual(2, stop.u64_code);
    stop = try h.run(&.{here});
    try s.expectAt(stop, .user_breakpoint, "main_call");
    const requests = s.guest.trap_requests.load(.monotonic);
    stop = try h.run(&.{here});
    try s.expectAt(stop, .user_breakpoint, "main_call");
    // out for the step off it and in again
    try testing.expectEqual(requests + 2, s.guest.trap_requests.load(.monotonic));

    const other = try s.other(stop.entity);
    const idle: engine.Breakpoint = .{ .vaddr_expr = "guest_idle", .id = 4 };
    _ = try h.push(.{ .kind = .freeze_thread, .entity = other });
    stop = try h.run(&.{ here, idle });
    try testing.expectEqual(1, stop.u64_code);
}

test "engine remote: halt, a program's end, and a connection lost" {
    var s: Session = .{};
    try s.begin(0);
    const h = &s.h;
    {
        defer s.end() catch {};
        const id = try s.go();
        h.ctrl.halt();
        const stop = try h.waitStopped(id);
        try testing.expectEqual(Cause.interrupted_by_halt, stop.cause);
        try testing.expect(!stop.entity.isZero());
        const again = try s.go();
        s.guest.hangUp();
        try testing.expectEqual(Cause.@"error", (try h.waitStopped(again)).cause);
        for (h.seen.items) |e| {
            if (e.kind == .end_proc) break try testing.expectEqualStrings("The connection was lost", e.string);
        } else return error.NotEnded;
        try testing.expectEqual(0, h.ctrl.read(stop.parent, stop.rip_vaddr, &.{}));
    }
}

test "engine remote: a target ended, by itself and by the user" {
    for ([_]bool{ true, false }) |itself| {
        var s: Session = .{};
        try s.begin(0);
        const h = &s.h;
        const stop = try h.run(&.{try s.bp("main_call")});
        try testing.expectEqual(Cause.user_breakpoint, stop.cause);
        if (itself) {
            s.guest.exits = 5;
            try testing.expectEqual(Cause.@"error", (try h.run(&.{})).cause);
            try testing.expectEqual(5, h.exitCode());
        } else {
            try testing.expectEqual(Cause.finished, (try h.waitStopped(try h.push(.{ .kind = .kill_all }))).cause);
            try testing.expectEqual(1, h.countSeen(.end_proc));
        }
        // a program on this machine may follow
        try h.launch(harness.c_program);
        _ = try h.run(&.{});
        try testing.expectEqual(2, h.countSeen(.new_proc));
        s.h.deinit();
        try testing.expectEqual(@as(rstd.gdbremote.Server.End, if (itself) .gone else .killed), try s.guest.finish());
    }
}

test "engine remote: what cannot be connected to says why" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    // a port that nothing listens at any more
    var freed: [32]u8 = undefined;
    const closed = blk: {
        var listener = try (try std.Io.net.IpAddress.parseIp4("127.0.0.1", 0)).listen(testing.io, .{});
        defer listener.deinit(testing.io);
        break :blk try std.mem.print(&freed, "{f}", .{listener.socket.address});
    };
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "nowhere", elf, "is no address" },
        .{ "192.0.2.7:1234", elf, "is not on this machine" },
        .{ closed, elf, "nothing listens at" },
        .{ closed, harness.c_program.exe, "is no ELF image" },
        .{ closed, "no/such.elf", "could not be read" },
    }) |x| {
        const e = try h.waitKind(try h.push(.{ .kind = .connect, .gdb = x[0], .cmd_line = &.{x[1]} }), .@"error");
        if (std.mem.find(u8, e.string, x[2]) == null) {
            std.debug.print("engine test: said \"{s}\", wanted \"{s}\"\n", .{ e.string, x[2] });
            return error.WrongMessage;
        }
    }
}
