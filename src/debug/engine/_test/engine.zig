//! The control thread on the programs `zig build test` builds for it
//! (`debuggee.c`, `debuggee.zig`): each is started without a window in a
//! job that a watchdog ends after `deadline_ms` and that ends it when
//! closed; every test kills what is left before it ends.
// cspell:ignore vaddr voff dbgi rdis

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const info = @import("../../info/__root__.zig");

const testing = std.testing;
const Io = std.Io;
const artifact = rstd.artifact;
const job = rstd.windows.job;
const kernel32 = rstd.win32.kernel32;
const Ctrl = engine.Ctrl;
const Event = engine.Event;
const Msg = engine.Msg;

/// How long a test may run before the watchdog ends its programs.
const deadline_ms = 60_000;

const Program = struct { exe: []const u8, src: []const u8 };
const c_program: Program = .{ .exe = build_options.debuggee_c_exe, .src = build_options.debuggee_c_src };
const zig_program: Program = .{ .exe = build_options.debuggee_zig_exe, .src = build_options.debuggee_zig_src };

const Harness = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    job: job.Job,
    stop: rstd.win32.foundation.HANDLE,
    watchdog: std.Thread,
    timed_out: std.atomic.Value(bool) = .init(false),
    di: *info.DebugInfo,
    ctrl: *Ctrl,
    next_msg_id: engine.MsgId = 1,
    seen: std.ArrayList(Event) = .empty,

    fn init(h: *Harness) !void {
        h.arena_state = .init(testing.allocator);
        errdefer h.arena_state.deinit();
        h.tmp = testing.tmpDir(.{});
        errdefer h.tmp.cleanup();
        h.job = try .create();
        errdefer h.job.close();
        h.stop = kernel32.CreateEventW(null, 1, 0, null) orelse return error.NoEvent;
        errdefer _ = kernel32.CloseHandle(h.stop);
        h.timed_out = .init(false);
        h.seen = .empty;
        h.next_msg_id = 1;
        h.watchdog = try std.Thread.spawn(.{}, watch, .{h});
        errdefer h.endWatchdog();
        h.di = try info.DebugInfo.init(testing.allocator, testing.io, .{
            .converter = &.{build_options.converter_exe},
            .rdis_dir = try h.arena().print(".zig-cache/tmp/{s}/rdis", .{h.tmp.sub_path}),
            .job = h.job.handle,
            .cpu_count = 4,
        });
        errdefer h.di.deinit();
        h.ctrl = try Ctrl.init(testing.allocator, testing.io, h.di, .{ .debug_info_wait_us = deadline_ms * 1000 });
    }

    fn watch(h: *Harness) void {
        if (kernel32.WaitForSingleObject(h.stop, deadline_ms) == .WAIT_TIMEOUT) {
            h.timed_out.store(true, .release);
            h.job.terminate(0xdead);
        }
    }

    fn endWatchdog(h: *Harness) void {
        _ = kernel32.SetEvent(h.stop);
        h.watchdog.join();
    }

    /// Ends the programs, then the control thread, which takes their last
    /// events.
    fn deinit(h: *Harness) void {
        h.job.terminate(1);
        h.ctrl.deinit();
        h.endWatchdog();
        h.job.close();
        _ = kernel32.CloseHandle(h.stop);
        h.di.deinit();
        h.tmp.cleanup();
        h.arena_state.deinit();
    }

    fn arena(h: *Harness) std.mem.Allocator {
        return h.arena_state.allocator();
    }

    /// `p` made absolute, as an editor names a breakpoint's file.
    fn absolute(h: *Harness, p: []const u8) ![]const u8 {
        return Io.Dir.cwd().realPathFileAlloc(testing.io, p, h.arena());
    }

    fn push(h: *Harness, m: Msg) !engine.MsgId {
        var copy = m;
        copy.msg_id = h.next_msg_id;
        h.next_msg_id += 1;
        try h.ctrl.pushMsgs(&.{copy});
        return copy.msg_id;
    }

    fn launch(h: *Harness, p: Program) !void {
        _ = try h.push(.{ .kind = .launch, .cmd_line = &.{p.exe}, .no_window = true, .job = h.job.handle });
    }

    /// The events until the `stopped` of message `id`, which it returns;
    /// the others go to `seen`.
    fn waitStopped(h: *Harness, id: engine.MsgId) !Event {
        const end = h.di.nowUs() + deadline_ms * 1000;
        while (true) {
            const now = h.di.nowUs();
            if (now >= end) {
                std.debug.print("engine test: no stop for message {d} in {d} ms\n", .{ id, deadline_ms });
                return error.Timeout;
            }
            const evs = try h.ctrl.waitEvents(h.arena(), (end - now) * 1000);
            for (evs) |e| {
                try h.seen.append(h.arena(), e);
                if (e.kind == .stopped and e.msg_id == id) {
                    if (h.timed_out.load(.acquire)) std.debug.print("engine test: the watchdog ended the programs after {d} ms\n", .{deadline_ms});
                    return e;
                }
            }
        }
    }

    fn run(h: *Harness, bps: []const engine.Breakpoint) !Event {
        return h.waitStopped(try h.push(.{ .kind = .run, .user_bps = bps }));
    }

    fn countSeen(h: *Harness, kind: engine.EventKind) usize {
        var n: usize = 0;
        for (h.seen.items) |e| {
            if (e.kind == kind) n += 1;
        }
        return n;
    }

    /// The exit code of the `end_proc` seen, if one was.
    fn exitCode(h: *Harness) ?u64 {
        for (h.seen.items) |e| {
            if (e.kind == .end_proc) return e.u64_code;
        }
        return null;
    }

    /// The source line of `vaddr` in the process `process`: its file's
    /// normal path and its number.
    fn lineOf(h: *Harness, process: engine.Handle, vaddr: u64) !struct { file: []const u8, line: u32 } {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const p = store.fromHandle(process) orelse return error.NoProcess;
        const module = p.moduleFromVaddr(vaddr) orelse return error.NoModule;
        const path = module.childFromKind(.debug_info_path) orelse return error.NoDebugInfo;
        const key = try h.di.keyFromPathTimestamp(path.string, path.timestamp);
        const r = try h.di.rdiFromKey(&access, key, true, h.di.nowUs() + deadline_ms * 1000) orelse return error.NoDebugInfo;
        const line = r.lineFromVoff(vaddr - module.vaddr_range.min);
        const file = r.normalPathFromSourceFile(r.sourceFileFromLine(line));
        return .{ .file = try h.arena().dupe(u8, file), .line = line.line_num };
    }

    /// The first address of the procedure `name` in the module that holds
    /// `vaddr`.
    fn procedureVaddr(h: *Harness, process: engine.Handle, vaddr: u64, name: []const u8) !u64 {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const p = store.fromHandle(process) orelse return error.NoProcess;
        const module = p.moduleFromVaddr(vaddr) orelse return error.NoModule;
        const path = module.childFromKind(.debug_info_path) orelse return error.NoDebugInfo;
        const key = try h.di.keyFromPathTimestamp(path.string, path.timestamp);
        const r = try h.di.rdiFromKey(&access, key, true, h.di.nowUs() + deadline_ms * 1000) orelse return error.NoDebugInfo;
        const voff = r.firstVoffFromProcedure(r.procedureFromName(name));
        if (voff == 0) return error.NoProcedure;
        return module.vaddr_range.min + voff;
    }
};

/// The 1-based number of the line marked `mark: name` in `src`.
fn markedLine(src_path: []const u8, name: []const u8) !u32 {
    var buf: [256]u8 = undefined;
    const want = try std.mem.print(&buf, "mark: {s}", .{name});
    const text = try Io.Dir.cwd().readFileAlloc(testing.io, src_path, testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(text);
    var it = std.mem.splitScalar(u8, text, '\n');
    var n: u32 = 1;
    while (it.next()) |line| : (n += 1) {
        if (std.mem.endsWith(u8, std.mem.trimEnd(u8, line, "\r "), want)) return n;
    }
    return error.NoMark;
}

fn expectFileIs(file: []const u8, src: []const u8) !void {
    const name = Io.Dir.path.basename(src);
    if (!std.ascii.endsWithIgnoreCase(file, name)) {
        std.debug.print("engine test: line in {s}, wanted {s}\n", .{ file, name });
        return error.WrongFile;
    }
}

/// A breakpoint on the line marked `mark`, then a run to the program's end.
fn stopAtLineThenExit(p: Program, mark: []const u8, want_mark: []const u8) !void {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const line = try markedLine(p.src, mark);
    try h.launch(p);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(p.src), .line = line, .id = 7 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    try testing.expectEqual(@as(u64, 7), stop.u64_code);
    try testing.expect(!stop.entity.isZero() and !stop.parent.isZero());
    try testing.expectEqual(@as(usize, 1), h.countSeen(.new_proc));

    // the thread's RIP is in the code of the line wanted
    const at = try h.lineOf(stop.parent, stop.rip_vaddr);
    try expectFileIs(at.file, p.src);
    try testing.expectEqual(try markedLine(p.src, want_mark), at.line);
    {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const t = store.fromHandle(stop.entity) orelse return error.NoThread;
        try testing.expectEqual(engine.EntityKind.thread, t.kind);
        try testing.expect(t.parent == store.fromHandle(stop.parent));
    }

    // on to the end, with no breakpoints
    h.seen.clearRetainingCapacity();
    const end = try h.run(&.{});
    try testing.expectEqual(engine.EventCause.@"error", end.cause);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    try testing.expectEqual(@as(u64, 0), store.count(.process));
}

test "engine: a C program stops at a marked line, then runs to its end" {
    try stopAtLineThenExit(c_program, "inner_body", "inner_body");
}

test "engine: a Zig program stops at a marked line, then runs to its end" {
    try stopAtLineThenExit(zig_program, "inner_body", "inner_body");
}

test "engine: a breakpoint on a line with no code stops at the next line with some" {
    try stopAtLineThenExit(c_program, "main_no_code", "main_call");
    try stopAtLineThenExit(zig_program, "main_no_code", "main_call");
}

test "engine: a breakpoint on a function's name stops at its first line" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(c_program);
    const stop = try h.run(&.{.{ .vaddr_expr = "deb_middle", .id = 3 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    try testing.expectEqual(@as(u64, 3), stop.u64_code);
    const at = try h.lineOf(stop.parent, stop.rip_vaddr);
    try expectFileIs(at.file, c_program.src);
    // the procedure's first address is its opening line's, before its body
    try testing.expect(at.line < try markedLine(c_program.src, "middle_call"));
    try testing.expect(at.line + 3 > try markedLine(c_program.src, "middle_call"));

    // then an address: the first of the function it calls
    const inner = try h.procedureVaddr(stop.parent, stop.rip_vaddr, "deb_inner");
    const again = try h.run(&.{.{ .vaddr_expr = try h.arena().print("0x{x}", .{inner}), .id = 4 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, again.cause);
    try testing.expectEqual(@as(u64, 4), again.u64_code);
    try testing.expectEqual(inner, again.rip_vaddr);
    h.seen.clearRetainingCapacity();
    _ = try h.run(&.{});
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
}

test "engine: kill ends a program stopped at a breakpoint" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(zig_program);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(zig_program.src), .line = try markedLine(zig_program.src, "middle_call") }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    h.seen.clearRetainingCapacity();
    const killed = try h.waitStopped(try h.push(.{ .kind = .kill, .entity = stop.parent, .exit_code = 99 }));
    try testing.expectEqual(engine.EventCause.finished, killed.cause);
    try testing.expect(killed.entity.eql(stop.parent));
    try testing.expectEqual(@as(?u64, 99), h.exitCode());
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    try testing.expectEqual(@as(u64, 0), store.count(.process));
}
