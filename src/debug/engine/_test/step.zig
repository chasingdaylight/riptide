//! Stepping on the programs `zig build test` builds: over, into and out of
//! lines, by instructions, and to a scope's exit.
// cspell:ignore vaddr
const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const disasm = @import("../../disasm/__root__.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Program = harness.Program;
const Event = engine.Event;
const c_program = harness.c_program;
const zig_program = harness.zig_program;
const markedLine = harness.markedLine;

/// Launches `p` and runs it to the line marked `mark`.
fn stopAt(h: *Harness, p: Program, mark: []const u8) !Event {
    try h.launch(p);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(p.src), .line = try markedLine(p.src, mark) }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    return stop;
}

/// A step that ends where it should: finished, on the same thread.
fn expectStep(h: *Harness, kind: engine.trap_net.Kind, from: Event) !Event {
    const ev = try h.step(kind, from.entity, from.parent, &.{});
    if (ev.cause != .finished) {
        std.debug.print("step test: {s} stopped with {s}\n", .{ @tagName(kind), @tagName(ev.cause) });
        return error.StepNotFinished;
    }
    try testing.expect(ev.entity.eql(from.entity));
    return ev;
}

fn expectAt(h: *Harness, ev: Event, p: Program, procedure: []const u8, line: u32) !void {
    const at = try h.lineOf(ev.parent, ev.rip_vaddr);
    const name = try h.procedureName(ev.parent, ev.rip_vaddr);
    if (!std.mem.endsWith(u8, name, procedure) or at.line != line) {
        std.debug.print("step test: at {s}:{d}, wanted {s}:{d}\n", .{ name, at.line, procedure, line });
        return error.WrongPlace;
    }
    try harness.expectFileIs(at.file, p.src);
}

/// Ends the program and checks it ran to its own end.
fn finish(h: *Harness) !void {
    h.seen.clearRetainingCapacity();
    _ = try h.run(&.{});
    try testing.expectEqual(@as(?u64, 13), h.exitCode());
}

test "step: over a line with a call, in C and in Zig" {
    inline for (.{ .{ c_program, "deb_middle" }, .{ zig_program, "middle" } }) |pp| {
        var h: Harness = undefined;
        try h.init();
        defer h.deinit();
        const p = pp[0];
        const line = try markedLine(p.src, "middle_call");
        const stop = try stopAt(&h, p, "middle_call");
        const over = try expectStep(&h, .step_over_line, stop);
        try expectAt(&h, over, p, pp[1], line + 1);
        try finish(&h);
    }
}

test "step: over a line with a function inlined into it" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const line = try markedLine(c_program.src, "inner_body");
    const stop = try stopAt(&h, c_program, "inner_body");
    const over = try expectStep(&h, .step_over_line, stop);
    try expectAt(&h, over, c_program, "deb_inner", line + 1);
    try finish(&h);
}

test "step: into a call, out of it, then over the rest of the line" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const line = try markedLine(c_program.src, "middle_call");
    const stop = try stopAt(&h, c_program, "middle_call");
    const into = try expectStep(&h, .step_into_line, stop);
    try testing.expectEqualStrings("deb_inner", try h.procedureName(into.parent, into.rip_vaddr));
    try testing.expectEqual(try h.procedureVaddr(into.parent, into.rip_vaddr, "deb_inner"), into.rip_vaddr);
    const out = try expectStep(&h, .step_out, into);
    // back in the caller, after the call, on the same line
    try expectAt(&h, out, c_program, "deb_middle", line);
    const over = try expectStep(&h, .step_over_line, out);
    try expectAt(&h, over, c_program, "deb_middle", line + 1);
    try finish(&h);
}

test "step: by instructions, never into the call stepped over" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const line = try markedLine(c_program.src, "middle_call");
    var at = try stopAt(&h, c_program, "middle_call");
    const first = at.rip_vaddr;
    const one = try expectStep(&h, .step_into_inst, at);
    try testing.expect(one.rip_vaddr != first);
    at = one;
    // over each instruction of the line: the call returns before the step ends
    var steps: usize = 0;
    while ((try h.lineOf(at.parent, at.rip_vaddr)).line == line) : (steps += 1) {
        if (steps > 64) return error.TooManySteps;
        const next = try expectStep(&h, .step_over_inst, at);
        try testing.expectEqualStrings("deb_middle", try h.procedureName(next.parent, next.rip_vaddr));
        at = next;
    }
    try expectAt(&h, at, c_program, "deb_middle", line + 1);
    try finish(&h);
}

test "step: to the exit of a function stops on its return" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, c_program, "inner_body");
    const exit = try expectStep(&h, .step_to_exit, stop);
    try testing.expectEqualStrings("deb_inner", try h.procedureName(exit.parent, exit.rip_vaddr));
    var code: [16]u8 = undefined;
    try testing.expect(try engine.memory.read(h.ctrl, exit.parent, exit.rip_vaddr, &code, null, h.ctrl.cache.nowUs() + 1_000_000));
    const inst = try disasm.fromCode(h.arena(), .x64, exit.rip_vaddr, &code, .intel);
    try testing.expect(inst.flags.@"return");
    try finish(&h);
}

test "step: over each line of main visits its marked lines in order" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    var at = try stopAt(&h, c_program, "main_first");
    for ([_][]const u8{ "main_call", "main_count", "main_return" }) |mark| {
        at = try expectStep(&h, .step_over_line, at);
        try expectAt(&h, at, c_program, "main", try markedLine(c_program.src, mark));
    }
    try finish(&h);
}

test "step: over a recursive call stays in the frame it started in" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, c_program, "count_call");
    const sp = (try h.ctrl.regBlock(stop.entity)).rsp;
    const over = try expectStep(&h, .step_over_line, stop);
    try expectAt(&h, over, c_program, "deb_count", try markedLine(c_program.src, "count_return"));
    try testing.expectEqual(sp, (try h.ctrl.regBlock(over.entity)).rsp);
    try finish(&h);
}

test "step: over a call that hits a breakpoint stops there" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, c_program, "middle_call");
    const line = try markedLine(c_program.src, "inner_body");
    const ev = try h.step(.step_over_line, stop.entity, stop.parent, &.{.{ .file_path = try h.absolute(c_program.src), .line = line, .id = 5 }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, ev.cause);
    try testing.expectEqual(@as(u64, 5), ev.u64_code);
    try expectAt(&h, ev, c_program, "deb_inner", line);
    try finish(&h);
}
