//! 32-bit functions without a frame pointer in the engine: the call stack
//! through them at every instruction, and their variables, by a PDB's frame
//! data and by DWARF's call frame information.

const std = @import("std");
const rstd = @import("rstd");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const crash_dump = @import("crash_dump.zig");

const testing = std.testing;
const Harness = harness.Harness;

const programs = [_]harness.Program{ harness.frames_program, harness.frames_dwarf_program };

/// The names of the program's functions on the stack of `ev`, up to `main`.
fn names(h: *Harness, ev: engine.Event) ![]const []const u8 {
    var access: rstd.artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const cs = try engine.call_stack.fromThread(h.ctrl, &access, ev.entity, true, true, h.ctrl.cache.nowUs() + harness.deadline_ms * 1000);
    var out: std.ArrayList([]const u8) = .empty;
    for (cs.concrete, 0..) |at, i| {
        const rip = cs.frames[at].regs.rip;
        const name = try h.procedureName(ev.parent, if (i == 0) rip else rip - 1);
        try out.append(h.arena(), name);
        if (std.mem.eql(u8, name, "main")) break;
    }
    return out.items;
}

fn stopAt(h: *Harness, p: harness.Program, mark: []const u8) !engine.Event {
    try h.launch(p);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(p.src), .line = try harness.markedLine(p.src, mark) }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    return stop;
}

test "engine: a call stack through 32-bit functions without a frame pointer" {
    for (programs) |p| {
        var h: Harness = undefined;
        try h.init();
        defer h.deinit();
        const stop = try stopAt(&h, p, "leaf_body");
        const got = try std.mem.join(h.arena(), " ", try names(&h, stop));
        try testing.expectEqualStrings("fr_leaf fr_popping fr_saving fr_aligned main", got);
        h.seen.clearRetainingCapacity();
        _ = try h.run(&.{});
        try testing.expectEqual(@as(?u64, 21), h.exitCode());
    }
}

test "engine: the variables of 32-bit functions without a frame pointer" {
    for (programs) |p| {
        for ([_][3][]const u8{
            .{ "leaf_return", "{cells[0]} {cells[1]} {cells[2]}", "3 4 7\n" },
            .{ "popping_call", "{sum}", "3\n" },
            .{ "saving_call", "{first}", "100\n" },
            .{ "aligned_call", "{row[0]} {row[7]} {after}", "1 8 77\n" },
        }) |x| {
            var h: Harness = undefined;
            try h.init();
            defer h.deinit();
            const stop = try stopAt(&h, p, x[0]);
            try testing.expectEqualStrings(x[2], try crash_dump.values(&h, stop, x[1]));
        }
    }
}

/// How deep the call stack is in the program's functions.
const order = [_][]const u8{ "main", "fr_aligned", "fr_saving", "fr_popping", "fr_leaf" };

test "engine: the call stack at each instruction of 32-bit functions without a frame pointer" {
    for (programs) |p| {
        var h: Harness = undefined;
        try h.init();
        defer h.deinit();
        var at = try stopAt(&h, p, "main_call");
        var steps: usize = 0;
        var deepest: usize = 0;
        while (steps < 400) : (steps += 1) {
            const got = try names(&h, at);
            // every caller is there, in its place
            errdefer std.debug.print("{s}: step {d} at 0x{x}: {s}\n", .{ p.exe, steps, at.rip_vaddr, std.mem.join(h.arena(), " ", got) catch "" });
            try testing.expect(got.len != 0 and got.len <= order.len);
            for (got, 0..) |name, i| try testing.expectEqualStrings(order[got.len - 1 - i], name);
            deepest = @max(deepest, got.len);
            if (deepest == order.len and got.len == 1) break;
            at = try h.step(.step_into_inst, at.entity, at.parent, &.{});
        }
        try testing.expectEqual(order.len, deepest);
        try testing.expect(steps < 400);
    }
}
