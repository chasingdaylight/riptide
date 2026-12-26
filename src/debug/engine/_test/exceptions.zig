//! The debuggee's output and exceptions (#259), on a program `zig build
//! test` builds: its debug strings and its standard output through a
//! pipe, an exception it handles not stopping it unless its code's filter
//! is on, and a read through a null pointer stopping it at its line.
const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const artifact = rstd.artifact;
const Harness = harness.Harness;
const Event = engine.Event;
const markedLine = harness.markedLine;
const exception_codes = engine.exception_codes;

const program: harness.Program = .{ .exe = build_options.debuggee_exceptions_exe, .src = build_options.debuggee_exceptions_src };

/// Launches the program with its output piped back, and runs it with
/// `filters` until it stops.
fn runWith(h: *Harness, filters: exception_codes.Filters) !Event {
    _ = try h.push(.{ .kind = .launch, .cmd_line = &.{program.exe}, .no_window = true, .capture_output = true, .job = h.job.handle });
    return h.waitStopped(try h.push(.{ .kind = .run, .exception_filters = filters }));
}

fn expectLine(h: *Harness, process: engine.Handle, vaddr: u64, mark: []const u8) !void {
    const at = try h.lineOf(process, vaddr);
    try harness.expectFileIs(at.file, program.src);
    try testing.expectEqual(try markedLine(program.src, mark), at.line);
}

/// The program's standard output as it came, waiting for `want` to come
/// whole: the pipe is read on a thread of its own.
fn waitOutput(h: *Harness, want: []const u8) ![]const u8 {
    const end = h.di.nowUs() + harness.deadline_ms * 1000;
    while (true) {
        var out: std.ArrayList(u8) = .empty;
        for (h.seen.items) |e| {
            if (e.kind == .output) try out.appendSlice(h.arena(), e.string);
        }
        if (std.mem.find(u8, out.items, want) != null) return out.items;
        const now = h.di.nowUs();
        if (now >= end) return out.items;
        for (try h.ctrl.waitEvents(h.arena(), (end - now) * 1000)) |e| try h.seen.append(h.arena(), e);
    }
}

test "engine: debug strings, standard output piped, a null read stopping at its line" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try runWith(&h, exception_codes.defaults());
    // the division by zero it handles went back to it
    try testing.expectEqual(engine.EventCause.interrupted_by_exception, stop.cause);
    try testing.expectEqual(@as(u32, 0xc0000005), stop.exception_code);
    try testing.expectEqual(engine.ExceptionKind.memory_read, stop.exception_kind);
    try testing.expectEqual(@as(u64, 0), stop.vaddr_rng.min);
    try expectLine(&h, stop.parent, stop.rip_vaddr, "null_read");
    // the range it named is the process's
    {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const process = store.fromHandle(stop.parent) orelse return error.TestUnexpectedResult;
        const note = process.childFromKind(.address_range_annotation) orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings("deb pool", note.string);
        try testing.expectEqual(@as(u64, 48), note.vaddr_range.max - note.vaddr_range.min);
    }
    // the demon gathers a run's strings into one event, as the reference does
    var strings: std.ArrayList(u8) = .empty;
    for (h.seen.items) |e| {
        if (e.kind == .debug_string) try strings.appendSlice(h.arena(), e.string);
    }
    try testing.expectEqualStrings("deb: one\ndeb: two\n", strings.items);
    try testing.expect(std.mem.find(u8, try waitOutput(&h, "deb: out"), "deb: out") != null);
}

test "engine: an exception the program handles stops it where its code's filter is on" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    var filters = exception_codes.defaults();
    filters.set(exception_codes.indexOf(0xc0000094) orelse return error.TestUnexpectedResult);
    const stop = try runWith(&h, filters);
    try testing.expectEqual(engine.EventCause.interrupted_by_exception, stop.cause);
    try testing.expectEqual(@as(u32, 0xc0000094), stop.exception_code);
    // it stops in RaiseException; the program's own frame is the call's line
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const cs = try engine.call_stack.fromThread(h.ctrl, &access, stop.entity, true, true, h.ctrl.cache.nowUs() + harness.deadline_ms * 1000);
    for (cs.concrete[1..]) |i| {
        const rip = cs.frames[i].regs.rip;
        // a caller's return address is past its call; its line is the call's
        if (h.lineOf(stop.parent, rip - 1)) |_| {
            return expectLine(&h, stop.parent, rip - 1, "raise");
        } else |_| {}
    }
    return error.TestUnexpectedResult;
}

test "engine: Run keeps an exception from the program or gives it, and always gives a C++ one" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    var filters = exception_codes.defaults();
    for ([_]u32{ 0xc0000094, 0xe06d7363, 0x20474343 }) |code| filters.set(exception_codes.indexOf(code) orelse return error.TestUnexpectedResult);
    _ = try h.push(.{ .kind = .launch, .cmd_line = &.{build_options.throws_exe}, .no_window = true, .job = h.job.handle });
    for ([_]u32{ 0xc0000094, 0xc0000094, 0xe06d7363, 0x20474343 }, 0..) |code, i| {
        // each run is from the stop before
        const stop = try h.waitStopped(try h.push(.{ .kind = .run, .exception_filters = filters, .run_flags = .{ .give_exception = i == 2 } }));
        try testing.expectEqual(engine.EventCause.interrupted_by_exception, stop.cause);
        try testing.expectEqual(code, stop.exception_code);
    }
    _ = try h.waitStopped(try h.push(.{ .kind = .run, .exception_filters = filters }));
    // the first alone was kept from it
    try testing.expectEqual(@as(?u64, 2 + 4 + 8), h.exitCode());
}

test "engine: exception codes by name, and their filters' defaults" {
    try testing.expectEqualStrings("Access Violation", exception_codes.display(0xc0000005));
    try testing.expectEqualStrings("", exception_codes.display(0x12345678));
    const defaults = exception_codes.defaults();
    try testing.expect(exception_codes.stops(defaults, 0xc0000005));
    try testing.expect(!exception_codes.stops(defaults, 0xc0000094));
    try testing.expect(!exception_codes.stops(defaults, 0x12345678));
    try testing.expectEqual(exception_codes.indexOf(0xc0000094), exception_codes.indexOfSetting("win32_integer_division_by_zero"));
    try testing.expectEqual(@as(?usize, null), exception_codes.indexOfSetting("integer_division_by_zero"));
}
