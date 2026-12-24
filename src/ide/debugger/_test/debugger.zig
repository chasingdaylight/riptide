//! Tests: the debugger's commands made the engine's messages from made-up
//! state and its events kept; breakpoints toggled from the window by F9 and
//! the margin, kept in the project, and the margins' marks of a file; and a
//! C debuggee run to a breakpoint through the window's frame, its line
//! marked, its call stack found, its frames' locals read (#251) and edited
//! (#351), then killed (#250).

const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const availability = @import("../../availability.zig");
const commands = @import("../commands.zig");
const margins = @import("../margins.zig");
const engine = @import("../../../debug/engine/__root__.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const Availability = @import("../../../ui/commands/Availability.zig");
const Debugger = @import("../Debugger.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const watch_views = @import("../watch/views.zig");
const commit_value = @import("../commit_value.zig");
const watch_rows = @import("../watch/text_rows.zig");
const Engine = @import("../Engine.zig");
const frames = @import("../frames.zig");
const Mark = @import("../../../ui/__root__.zig").editor.debug_margins.Mark;
const Settings = @import("../../../project/Settings.zig");
const Target = @import("../../../project/debugging.zig").Target;

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

fn kinds(d: *const Debugger, out: []engine.MsgKind) []engine.MsgKind {
    for (d.msgs.items, 0..) |m, i| out[i] = m.kind;
    return out[0..d.msgs.items.len];
}

test "ide debugger: run launches the target without a window, then runs with the breakpoints" {
    var d: Debugger = .init(testing.allocator);
    defer d.deinit();
    const targets = [_]Target{
        .{ .executable = "other.exe" },
        .{ .executable = "bin/app.exe", .arguments = " -v \"a b\" ", .enabled = true },
    };
    const bps = [_]engine.Breakpoint{.{ .id = 1, .file_path = "C:/p/main.c", .line = 4 }};
    try d.push(.run);
    try d.tick(.{ .targets = &targets, .breakpoints = &bps, .folder = "C:/p" });
    var buf: [8]engine.MsgKind = undefined;
    try testing.expectEqualSlices(engine.MsgKind, &.{ .launch, .run }, kinds(&d, &buf));
    const l = d.msgs.items[0];
    try testing.expectEqual(@as(usize, 3), l.cmd_line.len);
    try testing.expect(std.ascii.endsWithIgnoreCase(l.cmd_line[0], "app.exe"));
    try testing.expect(Io.Dir.path.isAbsolute(l.cmd_line[0]));
    try testing.expectEqualStrings("-v", l.cmd_line[1]);
    try testing.expectEqualStrings("\"a b\"", l.cmd_line[2]);
    try testing.expectEqualStrings("C:/p", l.path);
    try testing.expect(l.no_window and l.env_inherit);
    const r = d.msgs.items[1];
    try testing.expectEqual(@as(usize, 1), r.user_bps.len);
    try testing.expectEqual(@as(u32, 4), r.user_bps[0].line);
    try testing.expect(r.msg_id > l.msg_id);
    try testing.expect(d.running and d.active());
}

test "ide debugger: a stop is kept, run continues, restart kills and launches, the end clears" {
    var d: Debugger = .init(testing.allocator);
    defer d.deinit();
    const targets = [_]Target{.{ .executable = "C:/p/app.exe" }};
    const in: Debugger.Inputs = .{ .targets = &targets, .folder = "C:/p" };
    const thread: engine.Handle = .{ .index = 1, .gen = 1 };
    const process: engine.Handle = .{ .index = 2, .gen = 1 };
    try d.apply(&.{
        .{ .kind = .new_proc, .entity = process },
        .{ .kind = .started },
        .{ .kind = .stopped, .cause = .user_breakpoint, .entity = thread, .parent = process, .rip_vaddr = 0x1000, .string = "why" },
    });
    try testing.expect(!d.running and d.active());
    const s = d.stopped orelse return error.TestUnexpectedResult;
    try testing.expect(s.thread.eql(thread) and s.process.eql(process));
    try testing.expectEqual(@as(u64, 0x1000), s.vaddr);
    try testing.expect(d.place_pending);
    try testing.expectEqualStrings("why", (d.last_stop orelse return error.TestUnexpectedResult).string);

    var buf: [8]engine.MsgKind = undefined;
    try d.push(.run);
    try d.tick(in);
    try testing.expectEqualSlices(engine.MsgKind, &.{.run}, kinds(&d, &buf));
    d.msgs.clearRetainingCapacity();
    try d.push(.restart);
    try d.tick(in);
    try testing.expectEqualSlices(engine.MsgKind, &.{ .kill_all, .launch, .run }, kinds(&d, &buf));
    try d.apply(&.{.{ .kind = .end_proc, .entity = process, .u64_code = 1 }});
    try testing.expect(d.stopped == null);
    try testing.expectEqual(@as(u32, 0), d.processes);
}

test "ide debugger: a launch with no target to start says so" {
    var d: Debugger = .init(testing.allocator);
    defer d.deinit();
    try d.push(.run);
    try testing.expectError(error.NoTarget, d.tick(.{}));
    // two, neither enabled: which one is not known
    const two = [_]Target{ .{ .executable = "a.exe" }, .{ .executable = "b.exe" } };
    try d.push(.launch_and_run);
    try testing.expectError(error.NoTarget, d.tick(.{ .targets = &two, .folder = "C:/p" }));
    try testing.expectEqual(@as(usize, 0), d.msgs.items.len);
    // one, not enabled, is the one
    try d.push(.launch_and_run);
    try d.tick(.{ .targets = two[0..1], .folder = "C:/p" });
    try testing.expectEqual(@as(usize, 2), d.msgs.items.len);
}

test "ide debugger: breakpoints changed while a run goes on refresh it" {
    var d: Debugger = .init(testing.allocator);
    defer d.deinit();
    const targets = [_]Target{.{ .executable = "C:/p/app.exe" }};
    const one = [_]engine.Breakpoint{.{ .id = 1, .file_path = "C:/p/main.c", .line = 4 }};
    const two = one ++ [_]engine.Breakpoint{.{ .id = 2, .file_path = "C:/p/main.c", .line = 9 }};
    try d.push(.run);
    try d.tick(.{ .targets = &targets, .breakpoints = &one, .folder = "C:/p" });
    try d.apply(&.{ .{ .kind = .new_proc }, .{ .kind = .started } });
    // the same breakpoints: nothing more
    try d.tick(.{ .targets = &targets, .breakpoints = &one, .folder = "C:/p" });
    try testing.expectEqual(@as(usize, 2), d.msgs.items.len);
    try d.tick(.{ .targets = &targets, .breakpoints = &two, .folder = "C:/p" });
    var buf: [8]engine.MsgKind = undefined;
    try testing.expectEqualSlices(engine.MsgKind, &.{ .launch, .run, .run }, kinds(&d, &buf));
    try testing.expectEqual(@as(usize, 2), d.msgs.items[2].user_bps.len);
}

fn enabled(f: *Fixture, name: []const u8) bool {
    return Availability.of(availability.of(&f.frame), name).enabled;
}

/// Clicks the middle of the box whose string ends with `suffix`.
fn clickSuffix(f: *Fixture, suffix: []const u8) !void {
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const b = harness.findSuffix(root, suffix) orelse return error.TestUnexpectedResult;
    const at = b.rect.center();
    try f.h.moveMouse(at.x, at.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try f.step();
}

fn breakpointLines(f: *Fixture, out: []u32) ![]u32 {
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    const items = p.settings.debugging.breakpoints.items;
    for (items, 0..) |b, i| out[i] = b.line;
    return out[0..items.len];
}

test "ide debugger: F9 and the margin toggle breakpoints, kept in the project, and the margins' marks" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "main.c", .data = "int main(void) {\n  int x = 1;\n  return x;\n}\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const path = try a.print("{s}/main.c", .{root});
    try f.frame.openFile(path);
    for (0..3) |_| try f.step();
    const d = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try testing.expect(enabled(&f, "toggle_breakpoint") and enabled(&f, "run"));
    try testing.expect(!enabled(&f, "kill_all") and !enabled(&f, "halt") and !enabled(&f, "step_out"));

    // F9 at the cursor's line, the second
    try d.buf.setSelections(&.{.at(d.buf.lineStart(1))}, 0);
    try f.key(.f9, 0);
    var buf: [8]u32 = undefined;
    try testing.expectEqualSlices(u32, &.{2}, try breakpointLines(&f, &buf));
    const saved = try tmp.dir.readFileAlloc(io, Settings.file_name, a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, saved, "\"main.c:2:1\"") != null);

    // an empty row of the catchall margin, then the breakpoint's own
    try clickSuffix(&f, "line_margin_c_2_2");
    try testing.expectEqualSlices(u32, &.{ 2, 3 }, try breakpointLines(&f, &buf));
    try clickSuffix(&f, "line_margin_c_1_1");
    try testing.expectEqualSlices(u32, &.{3}, try breakpointLines(&f, &buf));

    // a made-up stop on the fourth line, by an exception
    const p = if (f.frame.projects.current) |*pr| pr else return error.TestUnexpectedResult;
    const full = try Io.Dir.path.join(a, &.{ p.root, "main.c" });
    f.frame.debugger.stopped = .{ .thread = .{ .index = 1, .gen = 1 }, .process = .{ .index = 2, .gen = 1 }, .vaddr = 0, .place = .{ .file = full, .line = 4 } };
    f.frame.debugger.last_stop = .{ .kind = .stopped, .cause = .interrupted_by_exception };
    const ms = try margins.marks(&f.frame, a, path);
    try testing.expectEqual(@as(usize, 2), ms.len);
    try testing.expect(ms[0].kind == .breakpoint and ms[0].line == 2);
    try testing.expect(ms[1].kind == .thread and ms[1].line == 3 and ms[1].bad);
    try testing.expectEqual(@as(usize, 0), (try margins.marks(&f.frame, a, "other.c")).len);

    // a frame selected in the call stack: the thread marked at its line,
    // unwound where the frame is a caller's, not where it is the function
    // its own frame inlines
    const regs = std.mem.zeroes(frames.RegBlock);
    const rows = [_]frames.Row{
        .{ .place = .{ .file = full, .line = 4 }, .vaddr = 0, .regs = regs, .inline_depth = 1 },
        .{ .place = .{ .file = full, .line = 3 }, .vaddr = 0, .regs = regs },
        .{ .place = .{ .file = full, .line = 2 }, .vaddr = 0, .regs = regs, .unwind_count = 1 },
    };
    f.frame.debugger.stack.rows = &rows;
    defer {
        f.frame.debugger.stack.rows = &.{};
        f.frame.debugger.stack.selected = 0;
    }
    f.frame.debugger.stack.selected = 1;
    const inner = try margins.marks(&f.frame, a, path);
    try testing.expect(inner[1].kind == .thread and inner[1].line == 2 and !inner[1].unwound);
    // the function inlined at the frame's address, on its own line too
    try testing.expect(inner.len == 3 and inner[2].kind == .thread and inner[2].line == 3);
    f.frame.debugger.stack.selected = 2;
    const caller = try margins.marks(&f.frame, a, path);
    try testing.expect(caller[1].kind == .thread and caller[1].line == 1 and caller[1].unwound);
    f.frame.debugger.stopped = null;
}

/// Ends the job's programs if the test runs past its time.
pub const Watchdog = struct {
    job: Job,
    done: Io.Event = .unset,
    thread: std.Thread = undefined,

    pub fn watch(w: *Watchdog) void {
        w.done.waitTimeout(testing.io, .{ .duration = .{ .raw = .fromSeconds(120), .clock = .awake } }) catch w.job.terminate(0xdead);
    }

    pub fn end(w: *Watchdog) void {
        w.done.set(testing.io);
        w.thread.join();
    }
};

pub fn wakeTest(ctx: ?*anyopaque) void {
    const e: *Io.Event = @ptrCast(@alignCast(ctx orelse return));
    e.set(testing.io);
}

/// Steps until `cond` holds, waiting for the engine's wake between steps,
/// for two minutes at most.
pub fn stepUntil(f: *Fixture, woke: *Io.Event, comptime cond: fn (*Fixture) bool) !void {
    for (0..600) |_| {
        try f.step();
        if (cond(f)) return;
        woke.waitTimeout(testing.io, .{ .duration = .{ .raw = .fromMilliseconds(200), .clock = .awake } }) catch {};
        woke.reset();
    }
    return error.TestTimedOut;
}

fn stoppedWithPlace(f: *Fixture) bool {
    const s = f.frame.debugger.stopped orelse return false;
    return s.place != null and !f.frame.debugger.place_new;
}

/// Stopped at the breakpoint of a run to a line, its place found.
fn stoppedRunTo(f: *Fixture) bool {
    const ls = f.frame.debugger.last_stop orelse return false;
    return ls.cause == .user_breakpoint and ls.u64_code == 0 and stoppedWithPlace(f);
}

fn stackFound(f: *Fixture) bool {
    return f.frame.debugger.stack.done;
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active();
}

/// The rows of `query` at frame `i`, once its debug info and the memory
/// they read are there: every row of `name` says `want`.
fn rowsOf(f: *Fixture, woke: *Io.Event, a: std.mem.Allocator, view: *eval.viz.View, i: usize, query: []const u8, name: []const u8, want: []const u8) ![]watch_rows.Row {
    f.frame.debugger.stack.selected = i;
    const ev = &f.frame.debugger.tables.evaluator;
    defer ev.release();
    for (0..600) |_| {
        ev.invalidate();
        const c = try ev.scope(0, watch_views.inputOf(&f.frame));
        const rows = try watch_rows.of(c, a, view, &ev.rules, query);
        // memory not yet read reads as zeros
        var vs: usize = 0;
        var zeros = false;
        for (rows) |r| {
            if (!std.mem.eql(u8, r.expr, name)) continue;
            if (std.mem.eql(u8, r.value, want)) vs += 1 else zeros = true;
        }
        if (!ev.pending and vs != 0 and !zeros) return rows;
        woke.waitTimeout(testing.io, .{ .duration = .{ .raw = .fromMilliseconds(200), .clock = .awake } }) catch {};
        woke.reset();
    }
    return error.TestTimedOut;
}

/// `text` written as the value of `expr` at frame `i`, as its cell does.
fn commitAt(f: *Fixture, a: std.mem.Allocator, i: usize, expr: []const u8, text: []const u8) !void {
    f.frame.debugger.stack.selected = i;
    const ev = &f.frame.debugger.tables.evaluator;
    defer ev.release();
    ev.invalidate();
    const c = try ev.scope(0, watch_views.inputOf(&f.frame));
    const dst = try eval.bundles.evalFromString(c, expr);
    try testing.expect(try commit_value.commit(c, a, dst, text));
}

/// A path for the settings: absolute, with forward slashes.
fn settingsPath(a: std.mem.Allocator, cwd: []const u8, p: []const u8) ![]const u8 {
    const full = try Io.Dir.path.resolveAlloc(a, &.{ cwd, p });
    std.mem.replaceScalar(u8, full, '\\', '/');
    return full;
}

test "ide debugger: Run debugs a C program to its breakpoint, its line marked, and Kill All ends it" {
    try expectDebugged(engine_harness.c_program);
}

test "ide debugger: a C program with DWARF is debugged as one with a PDB" {
    try expectDebugged(engine_harness.dwarf4_program);
    try expectDebugged(engine_harness.dwarf5_program);
}

/// `program`, built from debuggee.c, run to a breakpoint in its inlined
/// function: the margins, the call stack, the locals, a run to a line.
fn expectDebugged(program: engine_harness.Program) !void {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    const src = try settingsPath(a, cwd, program.src);
    const line = try engine_harness.markedLine(program.src, "twice_body");
    const settings = try a.print("target: {{ executable: \"{s}\", enabled: 1 }}\nbreakpoint: {{ source_location: \"{s}:{d}\" }}\n", .{ try settingsPath(a, cwd, program.exe), src, line });
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });

    const job: Job = try .create();
    defer job.close();
    var dog: Watchdog = .{ .job = job };
    dog.thread = try std.Thread.spawn(.{}, Watchdog.watch, .{&dog});
    defer dog.end();
    var woke: Io.Event = .unset;

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    f.frame.debugger.engine = try Engine.start(testing.allocator, io, .{
        .converter = &.{build_options.converter_exe},
        .rdis_dir = try a.print("{s}/rdis", .{root}),
        .job = job.handle,
        .launch_job = job.handle,
        .wake = wakeTest,
        .wake_ctx = &woke,
    });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("run", .{});
    try stepUntil(&f, &woke, stoppedWithPlace);
    try testing.expect(enabled(&f, "kill_all") and !enabled(&f, "halt"));
    const stop = f.frame.debugger.last_stop orelse return error.TestUnexpectedResult;
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    const expect_status = try a.print("Stopped at a breakpoint at debuggee.c:{d}", .{line});
    try testing.expectEqualStrings(expect_status, f.frame.status);
    // the stopped line is gone to, and marked in its margin
    try f.step();
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.ascii.endsWithIgnoreCase(t.expr, "debuggee.c"));
    const ms = try margins.marks(&f.frame, a, t.expr);
    var thread_line: ?u64 = null;
    for (ms) |m| if (m.kind == .thread and thread_line == null) {
        thread_line = m.line;
    };
    try testing.expectEqual(@as(?u64, line - 1), thread_line);

    // the call stack: the inlined function first, then its callers by line
    try stepUntil(&f, &woke, stackFound);
    const rows = f.frame.debugger.stack.rows;
    const names = [_][]const u8{ "deb_twice", "deb_inner", "deb_middle", "deb_outer", "main" };
    const marks = [_][]const u8{ "twice_body", "inner_body", "middle_call", "outer_call", "main_call" };
    try testing.expect(rows.len > names.len);
    for (names, marks, rows[0..names.len]) |n, m, r| {
        try testing.expectEqualStrings(n, r.place.procedure);
        try testing.expectEqual(@as(u64, try engine_harness.markedLine(program.src, m)), r.place.line);
    }
    try testing.expect(rows[0].inline_depth != 0 and rows[1].inline_depth == 0);
    try testing.expectEqual(rows[0].regs.rip, rows[1].regs.rip);

    // the locals of the inlined function with those of the one it is in, as
    // the reference lists them, then of that one
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    const twice = try rowsOf(&f, &woke, a, &view, 0, "query:locals", "v", "3");
    try testing.expect(watch_rows.find(twice, "r") != null);
    const inner = try rowsOf(&f, &woke, a, &view, 1, "query:locals", "v", "3");
    try testing.expectEqualStrings("3", (watch_rows.find(inner, "v") orelse return error.TestUnexpectedResult).value);
    const r = watch_rows.find(inner, "r") orelse return error.TestUnexpectedResult;
    try testing.expect(!r.is_error);
    // values edited: a local in memory and a register, read back (#351)
    try commitAt(&f, a, 1, "v", "40");
    _ = try rowsOf(&f, &woke, a, &view, 1, "query:locals", "v", "40");
    try commitAt(&f, a, 0, "rax", "0x1234");
    try stepUntil(&f, &woke, stackFound);
    try testing.expectEqual(@as(u64, 0x1234), f.frame.debugger.stack.rows[0].regs.rax);
    // the frame's CFA in its scope
    {
        const ev = &f.frame.debugger.tables.evaluator;
        defer ev.release();
        f.frame.debugger.stack.selected = 1;
        const c = try ev.scope(0, watch_views.inputOf(&f.frame));
        try testing.expect(c.interp.cfa != 0);
        try testing.expectEqual(f.frame.debugger.stack.rows[1].cfa, c.interp.cfa);
    }
    // a thread-local in Watch, read at the thread's storage
    try (try f.frame.projects.get(io)).setWatch(io, 0, "deb_tls");
    _ = try rowsOf(&f, &woke, a, &view, 0, "query:watches", "deb_tls", "5");
    f.frame.debugger.stack.selected = 0;
    // the call stack's table: each frame's function, from its address
    {
        const ev = &f.frame.debugger.tables.evaluator;
        defer ev.release();
        ev.invalidate();
        const c = try ev.scope(0, watch_views.inputOf(&f.frame));
        const table_rows = try watch_rows.of(c, a, &view, &ev.rules, "query:call_stack");
        try testing.expectEqual(rows.len, table_rows.len);
        for (names, table_rows[0..names.len]) |n, tr| try testing.expect(std.mem.find(u8, tr.value, n) != null);
        try testing.expect(std.mem.find(u8, table_rows[0].value, "[inlined]") != null);
    }
    // a caller's frame selected: the thread marked at its call, unwound
    f.frame.debugger.stack.selected = 2;
    var unwound: ?Mark = null;
    for (try margins.marks(&f.frame, a, t.expr)) |m| if (m.kind == .thread and m.selected and unwound == null) {
        unwound = m;
    };
    const um = unwound orelse return error.TestUnexpectedResult;
    try testing.expectEqual(try engine_harness.markedLine(program.src, "middle_call") - 1, um.line);
    try testing.expect(um.unwound);
    f.frame.debugger.stack.selected = 0;
    // the inlined function's line, and the line it is inlined at (#330)
    var at_twice = false;
    var at_inner = false;
    for (try margins.marks(&f.frame, a, t.expr)) |m| if (m.kind == .thread and m.selected) {
        if (m.line == line - 1) at_twice = true;
        if (m.line == try engine_harness.markedLine(program.src, "inner_body") - 1) at_inner = true;
    };
    try testing.expect(at_twice and at_inner);

    // run to main's return: a breakpoint for that run alone, marked while
    // it runs, a stop there, and the breakpoint gone
    const ret = try engine_harness.markedLine(program.src, "main_return");
    try f.frame.queue.push("run_to_line", .{ .string = try a.print("{s}:{d}", .{ src, ret }) });
    try f.step();
    var run_to = false;
    for (try margins.marks(&f.frame, a, t.expr)) |m| if (m.kind == .run_to and m.line == ret - 1) {
        run_to = true;
    };
    try testing.expect(run_to);
    try stepUntil(&f, &woke, stoppedRunTo);
    try testing.expectEqual(@as(?u32, ret), if (f.frame.debugger.stopped) |s| if (s.place) |pl| pl.line else null else null);
    try testing.expectEqual(@as(u32, 0), f.frame.debugger.run_to_line);
    // the thread marked there alone, from registers read after the run
    try stepUntil(&f, &woke, stackFound);
    var thread_lines: usize = 0;
    for (try margins.marks(&f.frame, a, t.expr)) |m| if (m.kind == .thread and m.selected) {
        try testing.expectEqual(ret - 1, m.line);
        thread_lines += 1;
    };
    try testing.expectEqual(@as(usize, 1), thread_lines);
    const p = if (f.frame.projects.current) |*pr| pr else return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 1), p.settings.debugging.breakpoints.items.len);
    try testing.expectEqual(@as(u64, 1), p.settings.debugging.breakpoints.items[0].hit_count);

    try f.frame.queue.push("kill_all", .{});
    try stepUntil(&f, &woke, ended);
    try testing.expectEqualStrings("The program exited with code 1", f.frame.status);
}
