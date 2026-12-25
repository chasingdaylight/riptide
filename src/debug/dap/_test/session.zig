//! Tests: sessions of the fake adapter `zig build test` builds
//! (`fake_adapter.zig`): a launch to a breakpoint, its call stack, scopes,
//! variables and watches, then run to the program's end; a launch to its
//! end, a step, a kill; a launch the adapter refuses, an adapter that ends
//! early and one that cannot be started, each said, none waited on long.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../../engine/__root__.zig");
const Session = @import("../Session.zig");
const Values = @import("../Values.zig");

const testing = std.testing;
const Io = std.Io;
const Event = engine.Event;

const Run = struct {
    arena: std.heap.ArenaAllocator,
    session: *Session,
    events: std.ArrayList(Event) = .empty,
    dir: []const u8,

    fn start(self: *Run, program: []const u8, args: []const []const u8, stop_on_entry: bool) !void {
        return self.startWith(build_options.fake_dap_exe, program, args, stop_on_entry, "");
    }

    fn startWith(self: *Run, adapter: []const u8, program: []const u8, args: []const []const u8, stop_on_entry: bool, extra: []const u8) !void {
        self.* = .{ .arena = .init(testing.allocator), .session = undefined, .dir = "" };
        const a = self.arena.allocator();
        const cwd = try std.process.currentPathAlloc(testing.io, a);
        self.dir = try Io.Dir.path.resolveAlloc(a, &.{ cwd, "zig-out" });
        const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, adapter });
        const path = try Io.Dir.path.join(a, &.{ self.dir, program });
        self.session = try Session.start(testing.allocator, testing.io, &.{exe}, cwd, .{ .launch = .{ .program = path, .args = args, .cwd = self.dir, .stop_on_entry = stop_on_entry, .extra = extra } }, .{});
    }

    fn attach(self: *Run, pid: u32) !void {
        self.* = .{ .arena = .init(testing.allocator), .session = undefined, .dir = "" };
        const cwd = try std.process.currentPathAlloc(testing.io, self.arena.allocator());
        const exe = try Io.Dir.path.resolveAlloc(self.arena.allocator(), &.{ cwd, build_options.fake_dap_exe });
        self.session = try Session.start(testing.allocator, testing.io, &.{exe}, cwd, .{ .attach = .{ .process = pid, .program = "prog.exe" } }, .{});
    }

    fn deinit(self: *Run) void {
        self.session.finish();
        self.arena.deinit();
    }

    /// Polls until `cond` holds, for five seconds at most.
    fn until(self: *Run, comptime cond: fn (*Run) bool) !void {
        return self.untilFor(cond, 500);
    }

    fn untilFor(self: *Run, comptime cond: fn (*Run) bool, polls: usize) !void {
        for (0..polls) |_| {
            for (try self.session.poll(self.arena.allocator())) |ev| try self.events.append(self.arena.allocator(), ev);
            if (cond(self)) return;
            try testing.io.sleep(.fromMilliseconds(10), .awake);
        }
        return error.TestTimedOut;
    }

    fn last(self: *const Run, kind: engine.EventKind) ?Event {
        var i = self.events.items.len;
        while (i > 0) {
            i -= 1;
            if (self.events.items[i].kind == kind) return self.events.items[i];
        }
        return null;
    }

    fn mainC(self: *Run) ![]const u8 {
        return Io.Dir.path.join(self.arena.allocator(), &.{ self.dir, "main.c" });
    }
};

fn framesReady(r: *Run) bool {
    return r.session.framesReady();
}

fn valuesReady(r: *Run) bool {
    return r.session.framesReady() and !r.session.values.waiting();
}

fn ended(r: *Run) bool {
    return r.session.state == .ended;
}

fn entry(v: *const Values, ids: []const Values.Id, name: []const u8) ?*const Values.Entry {
    for (ids) |id| if (v.get(id)) |e| if (std.mem.eql(u8, e.name, name)) return e;
    return null;
}

test "dap session: a launch to a breakpoint, its stack, variables and watches, then its end" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{}, false);
    defer r.deinit();
    const s = r.session;
    try s.setBreakpoints(&.{.{ .file = try r.mainC(), .line = 12, .number = 2 }});
    try s.setWatches(&.{ "x", "x + 1", "nope" });
    try r.until(valuesReady);

    const stop = r.last(.stopped) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    // the project's number of the breakpoint the adapter numbered 100
    try testing.expectEqual(@as(u64, 2), stop.u64_code);
    try testing.expectEqual(s.threadHandle(1), stop.entity);
    try testing.expect(r.last(.new_proc) != null and r.last(.started) != null);
    try testing.expectEqual(@as(usize, 2), s.threads.len);
    try testing.expectEqualStrings("main", s.frames[0].name);
    try testing.expectEqual(@as(u64, 12), s.frames[0].line);
    try testing.expectEqual(@as(usize, 1), s.modules.items.len);

    // the locals and registers; the globals, said to be expensive, not asked
    const v = &s.values;
    const locals = v.locals orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 2), locals.len);
    try testing.expectEqualStrings("3", (entry(v, locals, "x") orelse return error.TestUnexpectedResult).value);
    try testing.expectEqualStrings("rip", (v.get((v.registers orelse return error.TestUnexpectedResult)[0]) orelse return error.TestUnexpectedResult).name);
    // a struct's members once asked for
    const p_id = for (locals) |id| {
        if (std.mem.eql(u8, (v.get(id) orelse continue).name, "p")) break id;
    } else return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 0), (try v.childrenOf(p_id)).len);
    try r.until(valuesReady);
    const members = try v.childrenOf(p_id);
    try testing.expectEqual(@as(usize, 2), members.len);
    try testing.expectEqualStrings("2", (entry(v, members, "y") orelse return error.TestUnexpectedResult).value);
    // the watches, one that the adapter cannot evaluate saying why
    try testing.expectEqualStrings("4", (v.get(v.watch("x + 1") orelse return error.TestUnexpectedResult) orelse return error.TestUnexpectedResult).value);
    const nope = v.get(v.watch("nope") orelse return error.TestUnexpectedResult) orelse return error.TestUnexpectedResult;
    try testing.expect(nope.failed);
    try testing.expectEqualStrings("Cannot evaluate this.", nope.value);

    // run on to the end: its output, its exit code, the adapter ended
    try s.continueRun();
    try r.until(ended);
    try testing.expectEqualStrings("bye\n", (r.last(.output) orelse return error.TestUnexpectedResult).string);
    try testing.expectEqual(@as(u64, 3), (r.last(.end_proc) orelse return error.TestUnexpectedResult).u64_code);
    try testing.expectEqual(engine.EventCause.finished, (r.last(.stopped) orelse return error.TestUnexpectedResult).cause);
    try testing.expect(r.last(.@"error") == null);
}

test "dap session: a value given, hovers, and the next statement set" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{}, false);
    defer r.deinit();
    const s = r.session;
    const v = &s.values;
    try s.setBreakpoints(&.{.{ .file = try r.mainC(), .line = 12, .number = 1 }});
    try s.setWatches(&.{ "x", "x + 1" });
    try r.until(valuesReady);

    // a local as its scope's child: all of the frame is read again
    const locals = v.locals orelse return error.TestUnexpectedResult;
    try testing.expect(try s.setValue(locals[0], "7"));
    try r.until(xIs7);
    try testing.expectEqualStrings("8", (v.get(v.watch("x + 1") orelse return error.TestUnexpectedResult) orelse return error.TestUnexpectedResult).value);
    // a watch as an expression; what the adapter refuses says so
    try testing.expect(try s.setValue(v.watch("x") orelse return error.TestUnexpectedResult, "3"));
    try r.until(xIs3);
    try testing.expect(try s.setValue(v.watch("x + 1") orelse return error.TestUnexpectedResult, "3"));
    try r.until(failedOnce);
    try testing.expectEqualStrings("Cannot set this.", (r.last(.@"error") orelse return error.TestUnexpectedResult).string);

    // a hover is asked for once, and kept until the frame changes
    const h = (try s.hover("x")) orelse return error.TestUnexpectedResult;
    try testing.expect((v.get(h) orelse return error.TestUnexpectedResult).pending);
    try r.until(valuesReady);
    try testing.expectEqual(h, try s.hover("x"));
    try testing.expectEqualStrings("3", (v.get(h) orelse return error.TestUnexpectedResult).value);
    // an adapter that does not evaluate for hovers: the local of that name
    s.caps.evaluate_for_hovers = false;
    const p = (try s.hover("p")) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("{x=1, y=2}", (v.get(p) orelse return error.TestUnexpectedResult).value);
    try testing.expectEqual(null, try s.hover("x + 1"));

    // on to line 15, of two places the one on it, then to a line without code
    try s.setNext(try r.mainC(), 15);
    try r.until(atLine15);
    try testing.expectEqual(engine.EventCause.null, (r.last(.stopped) orelse return error.TestUnexpectedResult).cause);
    r.events.clearRetainingCapacity();
    try s.setNext(try r.mainC(), 40);
    try r.until(failedOnce);
    try testing.expectEqual(@as(u64, 15), s.frames[0].line);
}

fn local(r: *Run, name: []const u8) []const u8 {
    const v = &r.session.values;
    return if (entry(v, v.locals orelse return "", name)) |e| e.value else "";
}

fn xIs7(r: *Run) bool {
    return valuesReady(r) and std.mem.eql(u8, local(r, "x"), "7");
}

fn xIs3(r: *Run) bool {
    return valuesReady(r) and std.mem.eql(u8, local(r, "x"), "3");
}

fn failedOnce(r: *Run) bool {
    return r.last(.@"error") != null;
}

fn atLine15(r: *Run) bool {
    return framesReady(r) and r.session.frames[0].line == 15;
}

fn memoryRead(r: *Run) bool {
    return !r.session.memory.waiting() and !anyPending(r.session);
}

fn anyPending(s: *Session) bool {
    var it = s.memory.pages.valueIterator();
    while (it.next()) |p| if (p.pending or p.gen != s.memory.gen) return true;
    return false;
}

test "dap session: memory read by pages, and written" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{}, true);
    defer r.deinit();
    const s = r.session;
    try r.until(framesReady);
    var out: [4]u8 = undefined;
    try testing.expect((try s.memory.read(0x140001010, &out, null, null)).stale);
    try r.until(memoryRead);
    try testing.expect(!(try s.memory.read(0x140001010, &out, null, null)).any_bad);
    try testing.expectEqualSlices(u8, &.{ 0x55, 0x48, 0x89, 0xe5 }, &out);
    // no memory there: said to be bad, not asked for again
    _ = try s.memory.read(0x10, &out, null, null);
    try r.until(memoryRead);
    const none = try s.memory.read(0x10, &out, null, null);
    try testing.expect(none.any_bad and !none.stale);

    // written: read again, the bytes that changed known
    try testing.expect(try s.memory.write(0x140001010, &.{0x90}));
    const gen = s.memory.gen;
    try r.until(written);
    try testing.expect(s.memory.gen != gen);
    _ = try s.memory.read(0x140001010, &out, null, null);
    try r.until(pageRead);
    const got = try s.memory.read(0x140001010, &out, null, null);
    try testing.expect(got.any_changed and out[0] == 0x90);
    // where there is none, the adapter says so
    try testing.expect(try s.memory.write(0x10, &.{0x90}));
    try r.until(failedOnce);
    try testing.expectEqualStrings("There is no memory there.", (r.last(.@"error") orelse return error.TestUnexpectedResult).string);
}

fn written(r: *Run) bool {
    return r.session.memory.gen == 3;
}

fn pageRead(r: *Run) bool {
    const p = r.session.memory.pages.get(0x140001) orelse return false;
    return !p.pending and p.gen == r.session.memory.gen;
}

test "dap session: a breakpoint at an address, and one for one run" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{}, false);
    defer r.deinit();
    const s = r.session;
    const file = try r.mainC();
    const at: Session.Breakpoint = .{ .function = "0x140001018", .number = 4 };
    try s.setBreakpoints(&.{ .{ .file = file, .line = 12, .number = 1 }, at });
    try r.until(framesReady);
    // the line a run goes to is not the project's, and gone after the stop
    try s.setBreakpoints(&.{ .{ .file = file, .line = 12, .number = 1 }, at, .{ .file = file, .line = 15, .number = 0 } });
    try s.continueRun();
    try r.until(framesReady);
    try testing.expectEqual(@as(u64, 15), s.frames[0].line);
    try testing.expectEqual(@as(u64, 0), (r.last(.stopped) orelse return error.TestUnexpectedResult).u64_code);
    try s.setBreakpoints(&.{at});
    try s.continueRun();
    try r.until(framesReady);
    try testing.expectEqual(@as(u64, 18), s.frames[0].line);
    const stop = r.last(.stopped) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    try testing.expectEqual(@as(u64, 4), stop.u64_code);
}

test "dap session: a launch with no breakpoint runs to its end" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{}, false);
    defer r.deinit();
    try r.until(ended);
    try testing.expectEqual(@as(u64, 3), (r.last(.end_proc) orelse return error.TestUnexpectedResult).u64_code);
    try testing.expect(r.last(.@"error") == null);
}

test "dap session: a target's extra launch arguments are given as written" {
    var r: Run = undefined;
    try r.startWith(build_options.fake_dap_exe, "prog.exe", &.{}, true, "{ \"greeting\": \"hello\\n\" }");
    defer r.deinit();
    try r.until(framesReady);
    try testing.expectEqualStrings("hello\n", (r.last(.output) orelse return error.TestUnexpectedResult).string);
}

test "dap session: a stop at the entry point, a step a line on, and a kill" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{}, true);
    defer r.deinit();
    const s = r.session;
    try r.until(framesReady);
    try testing.expectEqual(engine.EventCause.entry_point, (r.last(.stopped) orelse return error.TestUnexpectedResult).cause);
    try testing.expectEqual(@as(u64, 10), s.frames[0].line);
    // another thread's stack, then the step of the stopped one
    try s.selectThread(2);
    try r.until(framesReady);
    try testing.expectEqualStrings("work", s.frames[0].name);
    try s.selectThread(1);
    try r.until(framesReady);
    try s.step(.over, false);
    try testing.expect(!s.isStopped());
    try r.until(framesReady);
    try testing.expectEqual(@as(u64, 11), s.frames[0].line);
    try s.kill();
    try r.until(ended);
    try testing.expect(r.last(.end_proc) != null);
    try testing.expect(r.last(.@"error") == null);
}

test "dap session: a launch the adapter refuses says why" {
    var r: Run = undefined;
    try r.start("missing.exe", &.{}, false);
    defer r.deinit();
    try r.until(ended);
    const err = r.last(.@"error") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("There was an error starting missing.exe: There is no such program.", err.string);
    try testing.expectEqual(@as(engine.MsgId, 1), err.msg_id);
    try testing.expect(r.last(.new_proc) == null);
}

test "dap session: an adapter that ends before the program is said, not waited on" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{"--crash"}, false);
    defer r.deinit();
    try r.until(ended);
    const err = r.last(.@"error") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("The debug adapter exited with code 0 before the program ended: It went wrong.", err.string);
    try testing.expectEqual(engine.EventCause.finished, (r.last(.stopped) orelse return error.TestUnexpectedResult).cause);
}

test "dap session: an adapter that lacks a DLL is said to" {
    var r: Run = .{ .arena = .init(testing.allocator), .session = undefined, .dir = "" };
    const a = r.arena.allocator();
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_dap_exe });
    r.session = try Session.start(testing.allocator, testing.io, &.{ exe, "--no-dll" }, cwd, .{ .launch = .{ .program = "prog.exe", .cwd = cwd } }, .{});
    defer r.deinit();
    try r.until(ended);
    const err = r.last(.@"error") orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.startsWith(u8, err.string, "The debug adapter exited with code 53 as it started, as Windows ends a program without a DLL it needs"));
}

test "dap session: lldb-dap is started to debug in its own process" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{"--env"}, true);
    defer r.deinit();
    try r.until(framesReady);
    try testing.expectEqualStrings("0", (r.last(.output) orelse return error.TestUnexpectedResult).string);
}

test "dap session: an adapter that cannot be started is said" {
    var r: Run = undefined;
    try r.startWith("zig-out/no-such-adapter.exe", "prog.exe", &.{}, false, "");
    defer r.deinit();
    try r.until(ended);
    const err = r.last(.@"error") orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.startsWith(u8, err.string, "The debug adapter could not be started"));
}

test "dap session: an adapter that does not answer the kill is ended by the second" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{"--stuck"}, true);
    defer r.deinit();
    try r.until(framesReady);
    try r.session.kill();
    try testing.expectError(error.TestTimedOut, r.untilFor(ended, 20));
    try r.session.kill();
    try r.until(ended);
    try testing.expect(r.last(.end_proc) != null);
    try testing.expect(r.last(.@"error") == null);
}

fn isBegun(r: *Run) bool {
    return r.session.begun;
}

/// What the debuggee wrote last.
fn wrote(r: *Run, text: []const u8) !void {
    const got = r.last(.output) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(text, got.string);
}

test "dap session: an attached process runs, is halted, and goes on once let go" {
    var r: Run = undefined;
    try r.attach(7);
    defer r.deinit();
    const s = r.session;
    try r.until(isBegun);
    try testing.expectEqual(Session.State.running, s.state);
    try s.pause();
    try r.until(framesReady);
    try s.detach();
    try r.until(ended);
    try wrote(&r, "let go");
}

test "dap session: a launched program goes on once let go, where the adapter can leave it" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{}, true);
    defer r.deinit();
    const s = r.session;
    try testing.expect(!s.canDetach());
    try r.until(framesReady);
    // an adapter without the capability would end it
    s.caps.terminate_debuggee = false;
    try testing.expect(!s.canDetach());
    try s.detach();
    try testing.expectEqual(Session.State.stopped, s.state);
    s.caps.terminate_debuggee = true;
    try s.detach();
    try r.until(ended);
    try wrote(&r, "let go");
}

test "dap session: an attached process is killed when asked, and one that cannot be attached to is said" {
    var r: Run = undefined;
    try r.attach(7);
    defer r.deinit();
    try r.until(isBegun);
    try r.session.kill();
    try r.until(ended);
    try wrote(&r, "ended");

    var x: Run = undefined;
    try x.attach(13);
    defer x.deinit();
    try x.until(ended);
    const e = x.last(.@"error") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("There was an error attaching to prog.exe: Access is denied.", e.string);
}

test "dap session: lldb-dap's stop at the entry is no exception" {
    var r: Run = undefined;
    try r.start("prog.exe", &.{"--lldb"}, true);
    defer r.deinit();
    try r.until(framesReady);
    const stop = r.last(.stopped) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(engine.EventCause.entry_point, stop.cause);
}

test "dap session: a pause and a crash in lldb-dap's and gdb's words on Windows" {
    for ([_][]const u8{ "--lldb", "--gdb" }) |arg| {
        var r: Run = undefined;
        try r.start("prog.exe", &.{arg}, false);
        defer r.deinit();
        const s = r.session;
        try r.until(isBegun);
        try s.pause();
        try r.until(framesReady);
        try testing.expectEqual(@as(u32, 4242), s.process_id);
        const stop = r.last(.stopped) orelse return error.TestUnexpectedResult;
        try testing.expectEqual(engine.EventCause.interrupted_by_halt, stop.cause);
        // not the thread Windows broke in with
        try testing.expectEqual(s.threadHandle(1), stop.entity);
        try testing.expect(s.frames[0].source != null and s.frames[1].source == null);
        if (!std.mem.eql(u8, arg, "--gdb")) continue;
        try s.continueRun();
        try r.until(framesReady);
        const crash = r.last(.stopped) orelse return error.TestUnexpectedResult;
        try testing.expectEqual(engine.EventCause.interrupted_by_exception, crash.cause);
        try testing.expectEqualStrings("signal", crash.string);
    }
}

test "dap session: what a program's code is for, as its adapter says" {
    for ([_][]const []const u8{ &.{}, &.{"--x86"} }, [_]rstd.arch.Arch{ .x64, .x86 }) |args, arch| {
        var r: Run = undefined;
        try r.start("prog.exe", args, true);
        defer r.deinit();
        try r.until(framesReady);
        try testing.expectEqual(arch, r.session.arch);
    }
}
