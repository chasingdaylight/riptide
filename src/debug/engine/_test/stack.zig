//! Registers, memory, call stacks and thread-local storage of a debuggee
//! stopped three calls deep (`debuggee.c`, `debuggee.zig`).

const std = @import("std");
const rstd = @import("rstd");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Harness = harness.Harness;
const Program = harness.Program;
const c_program = harness.c_program;
const zig_program = harness.zig_program;
const markedLine = harness.markedLine;
const deadline_ms = harness.deadline_ms;
const call_stack = engine.call_stack;
const memory = engine.memory;

fn deadline(h: *Harness) u64 {
    return h.ctrl.cache.nowUs() + deadline_ms * 1000;
}

/// Launches `p` and stops it at the line marked `mark`.
fn stopAt(h: *Harness, p: Program, mark: []const u8) !engine.Event {
    try h.launch(p);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(p.src), .line = try markedLine(p.src, mark) }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    return stop;
}

fn stackOf(h: *Harness, access: *artifact.Access, thread: engine.Handle) !engine.CallStack {
    const cs = try call_stack.fromThread(h.ctrl, access, thread, true, true, deadline(h));
    if (cs.frames.len == 0) return error.NoCallStack;
    return cs;
}

/// The stack of `p` stopped in its innermost function: that function, the
/// two that called it and main, each at the line of its call.
fn expectThreeDeep(p: Program, names: []const []const u8) !void {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, p, "inner_body");
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const cs = try stackOf(&h, &access, stop.entity);
    try testing.expect(cs.concrete.len >= 4);
    try testing.expectEqual(stop.rip_vaddr, cs.frames[cs.concrete[0]].regs.rip);
    const marks = [_][]const u8{ "inner_body", "middle_call", "outer_call", "main_call" };
    for (marks, names, 0..) |mark, name, i| {
        const rip = cs.frames[cs.concrete[i]].regs.rip;
        // a caller's return address is past its call; its line is the call's
        const at = if (i == 0) rip else rip - 1;
        const got = try h.procedureName(stop.parent, at);
        if (!std.mem.endsWith(u8, got, name)) {
            std.debug.print("engine test: frame {d} is in {s}, wanted {s}\n", .{ i, got, name });
            return error.WrongFrame;
        }
        const line = try h.lineOf(stop.parent, at);
        try harness.expectFileIs(line.file, p.src);
        try testing.expectEqual(try markedLine(p.src, mark), line.line);
    }
}

test "engine: a C program's stack three calls deep lists them and main" {
    try expectThreeDeep(c_program, &.{ "deb_inner", "deb_middle", "deb_outer", "main" });
}

test "engine: a Zig program's stack three calls deep lists them and main" {
    try expectThreeDeep(zig_program, &.{ "inner", "middle", "outer", "main" });
}

test "engine: the stack of programs with DWARF" {
    for ([_]Program{ harness.dwarf4_program, harness.dwarf5_program }) |p| try expectThreeDeep(p, &.{ "deb_inner", "deb_middle", "deb_outer", "main" });
    try expectThreeDeep(harness.zig_dwarf_program, &.{ "inner", "middle", "outer", "main" });
}

test "engine: a C function forced inline shows as its own frame" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, c_program, "twice_body");
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const cs = try stackOf(&h, &access, stop.entity);

    // the inlined call first, then the function it is inlined into
    try testing.expectEqual(@as(usize, 1), cs.concrete[0]);
    try testing.expectEqual(@as(u64, 1), cs.frames[0].inline_depth);
    try testing.expectEqual(@as(u64, 0), cs.frames[0].unwind_count);
    try testing.expectEqual(@as(u64, 0), cs.frames[1].inline_depth);
    try testing.expectEqual(&cs.frames[0], cs.frameFromUnwindAndInlineDepth(0, 1));
    try testing.expectEqual(&cs.frames[1], cs.frameFromUnwindAndInlineDepth(0, 0));
    const at = try h.rdiAt(&access, stop.parent, stop.rip_vaddr);
    const scope = at.r.scopeFromVoff(stop.rip_vaddr - at.base);
    try testing.expectEqualStrings("deb_twice", at.r.stringFromIdx(at.r.inlineSiteFromScope(scope).name_string_idx));
    try testing.expectEqualStrings("deb_inner", try h.procedureName(stop.parent, stop.rip_vaddr));

    // and the callers after it, as at any other line
    try testing.expect(cs.concrete.len >= 4);
    try testing.expectEqualStrings("deb_middle", try h.procedureName(stop.parent, cs.frames[cs.concrete[1]].regs.rip - 1));
}

test "engine: memory read through the cache equals a direct read" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, c_program, "inner_body");
    const base = blk: {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        break :blk (try h.rdiAt(&access, stop.parent, stop.rip_vaddr)).base;
    };
    const regs = try h.ctrl.regBlock(stop.entity);
    // three pages of the image from inside its first, and the top of the stack
    const ranges = [_][2]u64{ .{ base + 100, base + 100 + 3 * memory.page_size }, .{ regs.rsp, regs.rsp + 64 } };
    for (ranges) |r| {
        const direct = try h.arena().alloc(u8, @intCast(r[1] - r[0]));
        try testing.expectEqual(@as(u64, direct.len), h.ctrl.machines.read(stop.parent, r[0], direct));
        const s = try memory.slice(h.ctrl, h.arena(), stop.parent, r[0], r[1], true, deadline(&h));
        try testing.expect(!s.any_byte_bad and !s.stale);
        try testing.expectEqualSlices(u8, direct, s.data);
        const again = try h.arena().alloc(u8, direct.len);
        try testing.expect(try memory.read(h.ctrl, stop.parent, r[0], again, null, deadline(&h)));
        try testing.expectEqualSlices(u8, direct, again);
    }

    // the first page is never mapped: every byte is bad
    const none = try memory.slice(h.ctrl, h.arena(), stop.parent, 16, 48, true, deadline(&h));
    try testing.expect(none.any_byte_bad);
    try testing.expectEqual(@as(u64, 0xffff_ffff), none.byte_bad_flags[0]);
}

test "engine: frame 1's registers are the unwound ones" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, c_program, "inner_body");
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const cs = try stackOf(&h, &access, stop.entity);
    const top = cs.frames[cs.concrete[0]];
    const caller = cs.frames[cs.concrete[1]];

    // the registers read are frame 0's
    const regs = try h.ctrl.regBlock(stop.entity);
    try testing.expectEqual(regs.rip, top.regs.rip);
    try testing.expectEqual(regs.rsp, top.regs.rsp);

    // frame 1 returns into deb_middle, from the call just below its stack
    try testing.expectEqualStrings("deb_middle", try h.procedureName(stop.parent, caller.regs.rip - 1));
    try testing.expect(caller.regs.rsp > top.regs.rsp);
    // the frame is the one the call made at the caller's stack pointer
    try testing.expectEqual(caller.regs.rsp, top.cfa);
    var ret: [8]u8 = undefined;
    try testing.expect(try memory.read(h.ctrl, stop.parent, caller.regs.rsp - 8, &ret, null, deadline(&h)));
    try testing.expectEqual(caller.regs.rip, std.mem.readInt(u64, &ret, .little));
}

test "engine: a thread's TLS holds the C program's thread-local variable" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try stopAt(&h, c_program, "inner_body");
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const at = try h.rdiAt(&access, stop.parent, stop.rip_vaddr);
    const map = at.r.nameMap(at.r.element(.name_maps, @backingInt(rdi.format.NameMapKind.thread_variables)));
    const matches = at.r.matchesFromMapNode(at.r.nameMapLookup(map, "deb_tls"));
    try testing.expect(matches.len == 1);
    const off = rdi.location.toff(at.r.element(.thread_variables, matches.get(0)).location);

    const module = blk: {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const p = store.fromHandle(stop.parent) orelse return error.NoProcess;
        const m = p.moduleFromVaddr(stop.rip_vaddr) orelse return error.NoModule;
        break :blk m.handle;
    };
    const tls_vaddr = try engine.tls.cachedTlsVaddr(h.ctrl, stop.entity, module, deadline(&h), null);
    try testing.expect(tls_vaddr != 0);
    var value: [4]u8 = undefined;
    try testing.expect(try memory.read(h.ctrl, stop.parent, tls_vaddr + off, &value, null, deadline(&h)));
    try testing.expectEqual(@as(u32, 5), std.mem.readInt(u32, &value, .little));
}
