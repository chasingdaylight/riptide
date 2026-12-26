//! A 32-bit program in the engine: `debuggee.c` built for x86 stops at a
//! line, steps, and has its call stack, thread-local storage and globals as
//! the 64-bit one's; a data breakpoint; names from Windows's exports.

const std = @import("std");
const rstd = @import("rstd");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const crash_dump = @import("crash_dump.zig");

const testing = std.testing;
const Harness = harness.Harness;
const markedLine = harness.markedLine;
const program = harness.x86_program;

fn stopAt(h: *Harness, mark: []const u8) !engine.Event {
    return stopIn(h, program, mark);
}

fn stopIn(h: *Harness, p: harness.Program, mark: []const u8) !engine.Event {
    try h.launch(p);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(program.src), .line = try markedLine(program.src, mark) }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    try testing.expectEqual(rstd.arch.Arch.x86, h.ctrl.archOf(stop.parent));
    try testing.expectEqual(rstd.arch.Arch.x86, h.ctrl.archOf(stop.entity));
    return stop;
}

fn expectAt(h: *Harness, ev: engine.Event, procedure: []const u8, line: u32) !void {
    try testing.expectEqual(engine.EventCause.finished, ev.cause);
    try testing.expectEqualStrings(procedure, try h.procedureName(ev.parent, ev.rip_vaddr));
    try testing.expectEqual(line, (try h.lineOf(ev.parent, ev.rip_vaddr)).line);
}

fn finish(h: *Harness) !void {
    h.seen.clearRetainingCapacity();
    const end = try h.run(&.{});
    try testing.expectEqual(engine.EventCause.@"error", end.cause);
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
}

const Stack = struct {
    access: rstd.artifact.Access,
    cs: engine.CallStack,

    fn regs(s: *const Stack, i: usize) !rstd.arch.x64.RegBlock {
        return if (i < s.cs.concrete.len) s.cs.frames[s.cs.concrete[i]].regs.* else error.NoFrame;
    }
};

fn stackOf(h: *Harness, ev: engine.Event) !Stack {
    var access: rstd.artifact.Access = .init(testing.allocator);
    errdefer access.close(testing.io);
    const cs = try engine.call_stack.fromThread(h.ctrl, &access, ev.entity, true, true, h.ctrl.cache.nowUs() + harness.deadline_ms * 1000);
    return .{ .access = access, .cs = cs };
}

test "engine: a 32-bit program's call stack, thread-local variable and end" {
    for ([_]harness.Program{ program, harness.x86_dwarf_program }) |p| try expectStack(p);
}

test "engine: the variables of a 32-bit program with DWARF" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopIn(&h, harness.x86_dwarf_program, "count_return");
    try testing.expectEqualStrings("1 0 13 5\n", try crash_dump.values(&h, stop, "{n} {r} {deb_counter} {deb_tls}"));
    try finish(&h);
}

fn expectStack(of: harness.Program) !void {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopIn(&h, of, "inner_body");
    var stack = try stackOf(&h, stop);
    defer stack.access.close(testing.io);
    const marks = [_][]const u8{ "inner_body", "middle_call", "outer_call", "main_call" };
    for (marks, [_][]const u8{ "deb_inner", "deb_middle", "deb_outer", "main" }, 0..) |mark, name, i| {
        const rip = (try stack.regs(i)).rip;
        const at = if (i == 0) rip else rip - 1;
        try testing.expectEqualStrings(name, try h.procedureName(stop.parent, at));
        try testing.expectEqual(try markedLine(program.src, mark), (try h.lineOf(stop.parent, at)).line);
    }
    // down to Windows, whose modules' exports name the last frames
    var named = false;
    for (4..stack.cs.concrete.len) |i| {
        const rip = (try stack.regs(i)).rip;
        const module, const base = blk: {
            const store = h.ctrl.lockEntities();
            defer h.ctrl.unlockEntities();
            const p = store.fromHandle(stop.parent) orelse return error.NoProcess;
            const m = p.moduleFromVaddr(rip) orelse continue;
            break :blk .{ m.handle, m.vaddr_range.min };
        };
        const name = try h.ctrl.modules.exportName(h.arena(), module, rip - base) orelse continue;
        named = named or std.mem.startsWith(u8, name, "BaseThreadInitThunk");
    }
    try testing.expect(named);

    try testing.expectEqual(5, try h.globalInt(stop, "deb_tls"));
    try testing.expectEqual(0, try h.globalInt(stop, "deb_counter"));
    try finish(&h);
}

test "engine: a 32-bit program stepped into, out of, over, by instruction and to an exit" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const line = try markedLine(program.src, "middle_call");
    const stop = try stopAt(&h, "middle_call");
    const step = struct {
        fn step(t: *Harness, kind: engine.trap_net.Kind, from: engine.Event) !engine.Event {
            return t.step(kind, from.entity, from.parent, &.{});
        }
    }.step;
    const into = try step(&h, .step_into_line, stop);
    try testing.expectEqualStrings("deb_inner", try h.procedureName(into.parent, into.rip_vaddr));
    // stopped before the function has made its frame
    {
        var stack = try stackOf(&h, into);
        defer stack.access.close(testing.io);
        try testing.expectEqual(try h.procedureVaddr(into.parent, into.rip_vaddr, "deb_inner"), into.rip_vaddr);
        try testing.expectEqualStrings("deb_middle", try h.procedureName(into.parent, (try stack.regs(1)).rip - 1));
        try testing.expectEqualStrings("deb_outer", try h.procedureName(into.parent, (try stack.regs(2)).rip - 1));
    }
    const exit = try step(&h, .step_to_exit, into);
    try testing.expectEqualStrings("deb_inner", try h.procedureName(exit.parent, exit.rip_vaddr));
    {
        var stack = try stackOf(&h, exit);
        defer stack.access.close(testing.io);
        try testing.expectEqualStrings("deb_middle", try h.procedureName(exit.parent, (try stack.regs(1)).rip - 1));
    }
    var at = try step(&h, .step_out, exit);
    try expectAt(&h, at, "deb_middle", line);
    at = try step(&h, .step_over_line, at);
    try expectAt(&h, at, "deb_middle", line + 1);
    const before = at.rip_vaddr;
    at = try step(&h, .step_over_inst, at);
    try testing.expect(at.rip_vaddr > before and at.rip_vaddr <= before + 15);
    try finish(&h);
}

test "engine: a 32-bit program stepped off its breakpoint" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, "middle_call");
    const line = try markedLine(program.src, "middle_call");
    const bps = [_]engine.Breakpoint{.{ .file_path = try h.absolute(program.src), .line = line }};
    try expectAt(&h, try h.step(.step_over_line, stop.entity, stop.parent, &bps), "deb_middle", line + 1);
    try finish(&h);
}

test "engine: a data breakpoint in a 32-bit program" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    _ = try stopAt(&h, "main_first");
    const bp: engine.Breakpoint = .{ .vaddr_expr = "deb_counter", .size = 4, .flags = .{ .break_on_write = true }, .id = 3 };
    for ([_]i32{ 13, 13 }) |want| {
        const stop = try h.run(&.{bp});
        try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
        try testing.expectEqual(3, stop.u64_code);
        try testing.expectEqual(want, try h.globalInt(stop, "deb_counter"));
    }
    try finish(&h);
}
