//! Crash dumps opened (#704): dumps written here of the tests' own stopped
//! programs say of them what the engine did while they were there.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const fake = @import("../../info/_test/fake_symbol_server.zig");

const testing = std.testing;
const artifact = rstd.artifact;
const Harness = harness.Harness;
const Event = engine.Event;
const Demon = rstd.demon.Demon;
const RegBlock = rstd.arch.x64.RegBlock;

const null_read: harness.Program = .{ .exe = build_options.debuggee_exceptions_exe, .src = build_options.debuggee_exceptions_src };

fn deadline(h: *Harness) u64 {
    return h.ctrl.cache.nowUs() + harness.deadline_ms * 1000;
}

/// A dump of the process of `stop`, in the test's folder.
pub fn write(h: *Harness, stop: Event, name: []const u8, options: Demon.DumpOptions) ![]const u8 {
    const file = try h.tmp.dir.createFile(testing.io, name, .{});
    defer file.close(testing.io);
    try h.ctrl.machines.writeDump(stop.parent, file.handle, options);
    return h.absolute(try h.arena().print(".zig-cache/tmp/{s}/{s}", .{ h.tmp.sub_path, name }));
}

pub fn open(h: *Harness, path: []const u8) !Event {
    return h.waitStopped(try h.push(.{ .kind = .open_crash_dump, .path = path }));
}

/// Runs a copy of the C program, `copy` in the test's folder, its PDB beside.
fn launchCopy(h: *Harness, copy: []const u8) !void {
    const cwd = std.Io.Dir.cwd();
    const exe = harness.c_program.exe;
    try cwd.copyFile(exe, cwd, copy, testing.io, .{});
    const pdb = try h.arena().print("{s}.pdb", .{exe[0 .. exe.len - ".exe".len]});
    try cwd.copyFile(pdb, h.tmp.dir, std.Io.Dir.path.basename(pdb), testing.io, .{});
    try h.launch(.{ .exe = try h.absolute(copy), .src = harness.c_program.src });
}

pub fn killAll(h: *Harness) !void {
    _ = try h.waitStopped(try h.push(.{ .kind = .kill_all, .exit_code = 1 }));
}

fn processCount(h: *Harness) u64 {
    const store = h.ctrl.lockEntities();
    defer h.ctrl.unlockEntities();
    return store.count(.process);
}

/// The addresses of a thread's concrete frames.
pub fn stackOf(h: *Harness, thread: engine.Handle) ![]const u64 {
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const cs = try engine.call_stack.fromThread(h.ctrl, &access, thread, true, true, deadline(h));
    const out = try h.arena().alloc(u64, cs.concrete.len);
    for (out, cs.concrete) |*d, i| d.* = cs.frames[i].regs.rip;
    return out;
}

/// `text` with each `{expression}` its value in the thread of `stop`.
pub fn values(h: *Harness, stop: Event, text: []const u8) ![]const u8 {
    var s: engine.eval_scope.Scope = undefined;
    try s.begin(h.arena(), h.ctrl, stop.parent, stop.entity, &.{.{}});
    defer s.end();
    return s.message(h.arena(), text);
}

test "engine: a crash dump opened stops at its exception, as the program did" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(null_read);
    const live = try h.run(&.{});
    try testing.expectEqual(engine.EventCause.interrupted_by_exception, live.cause);
    const live_stack = try stackOf(&h, live.entity);
    const live_regs = try h.ctrl.regBlock(live.entity);
    var live_code: [64]u8 = undefined;
    try testing.expectEqual(64, h.ctrl.read(live.parent, live.rip_vaddr, &live_code));
    const exception: Demon.DumpException = .{ .code = live.exception_code, .address = live.rip_vaddr, .parameters = &.{ 0, live.vaddr_rng.min } };
    const dumps = [_][]const u8{
        try write(&h, live, "small.dmp", .{ .thread = live.entity, .exception = exception }),
        try write(&h, live, "full.dmp", .{ .thread = live.entity, .exception = exception, .full_memory = true }),
    };
    try killAll(&h);
    try testing.expectEqual(0, processCount(&h));

    for (dumps) |path| {
        const stop = try open(&h, path);
        try testing.expect(engine.isDump(stop.entity) and engine.isDump(stop.parent));
        try testing.expectEqual(engine.EventCause.interrupted_by_exception, stop.cause);
        try testing.expectEqual(live.exception_code, stop.exception_code);
        try testing.expectEqual(engine.ExceptionKind.memory_read, stop.exception_kind);
        try testing.expectEqual(live.rip_vaddr, stop.rip_vaddr);
        try testing.expectEqual(live.vaddr_rng.min, stop.vaddr_rng.min);

        const at = try h.lineOf(stop.parent, stop.rip_vaddr);
        try harness.expectFileIs(at.file, null_read.src);
        try testing.expectEqual(try harness.markedLine(null_read.src, "null_read"), at.line);
        try testing.expectEqualSlices(u64, live_stack, try stackOf(&h, stop.entity));
        const regs = try h.ctrl.regBlock(stop.entity);
        try testing.expectEqual(live_regs.rsp, regs.rsp);
        try testing.expectEqual(live_regs.rax, regs.rax);
        for (&live_regs.zmm, &regs.zmm) |*want, *got| try testing.expectEqualSlices(u8, &want.u8, &got.u8);

        // the code, whether the dump has it or the image's file does
        const code = try engine.memory.slice(h.ctrl, h.arena(), stop.parent, stop.rip_vaddr, stop.rip_vaddr + 64, true, deadline(&h));
        try testing.expect(!code.any_byte_bad);
        try testing.expectEqualSlices(u8, &live_code, code.data);
        const none = try engine.memory.slice(h.ctrl, h.arena(), stop.parent, 16, 48, true, deadline(&h));
        try testing.expectEqual(0xffff_ffff, none.byte_bad_flags[0]);

        // it neither changes nor runs
        try testing.expect(!h.ctrl.processWrite(stop.parent, regs.rsp, "\x00"));
        try testing.expect(!try h.ctrl.threadWriteRegs(stop.entity, &regs));
        _ = try h.waitStopped(try h.push(.{ .kind = .single_step, .entity = stop.entity, .parent = stop.parent }));
        try testing.expectEqual(live_regs.rip, (try h.ctrl.regBlock(stop.entity)).rip);

        _ = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = stop.parent }));
        try testing.expectEqual(0, processCount(&h));
        try testing.expectEqual(0, h.ctrl.read(stop.parent, regs.rsp, &live_code));
    }
}

test "engine: a crash dump's variables are the program's, thread-local ones too" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(harness.c_program);
    const src = harness.c_program.src;
    const live = try h.run(&.{.{ .file_path = try h.absolute(src), .line = try harness.markedLine(src, "count_return") }});
    const text = "{n} {r} {deb_counter} {deb_tls}";
    const want = try values(&h, live, text);
    try testing.expectEqualStrings("1 0 13 5\n", want);
    const path = try write(&h, live, "values.dmp", .{});

    // beside the program that goes on, which its handles are not of
    const dump = try open(&h, path);
    try testing.expectEqual(engine.EventCause.finished, dump.cause);
    try testing.expectEqual(2, processCount(&h));
    var there = dump;
    {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        for (try store.ofKind(h.arena(), .thread)) |t| if (engine.isDump(t.handle)) if (t.parent) |p| {
            const regs = try h.ctrl.regBlock(t.handle);
            if (regs.rip != live.rip_vaddr) continue;
            there.entity = t.handle;
            there.parent = p.handle;
            try testing.expectEqualStrings("main_thread", t.string);
        };
    }
    try testing.expect(!there.entity.isZero());
    const next = try h.run(&.{.{ .file_path = try h.absolute(src), .line = try harness.markedLine(src, "main_return") }});
    try testing.expectEqual(live.parent, next.parent);
    try testing.expectEqualStrings(want, try values(&h, there, text));
    try testing.expectEqualStrings(try h.arena().print("{d}\n", .{try h.globalInt(next, "deb_counter")}), try values(&h, next, "{deb_counter}"));
    try killAll(&h);
    try testing.expectEqual(0, processCount(&h));
}

test "engine: a crash dump whose program is gone has its lines, and not its code" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const cwd = std.Io.Dir.cwd();
    const copy = try h.arena().print(".zig-cache/tmp/{s}/gone.exe", .{h.tmp.sub_path});
    try launchCopy(&h, copy);
    const src = harness.c_program.src;
    const live = try h.run(&.{.{ .file_path = try h.absolute(src), .line = try harness.markedLine(src, "inner_body") }});
    const path = try write(&h, live, "gone.dmp", .{ .thread = live.entity, .exception = .{ .code = 0x80000003, .address = live.rip_vaddr } });
    try killAll(&h);
    // another program where it was
    try cwd.copyFile(null_read.exe, cwd, copy, testing.io, .{});

    const stop = try open(&h, path);
    try testing.expectEqual(engine.EventCause.interrupted_by_trap, stop.cause);
    try testing.expectEqual(try harness.markedLine(src, "inner_body"), (try h.lineOf(stop.parent, stop.rip_vaddr)).line);
    const at = try h.procedureVaddr(stop.parent, stop.rip_vaddr, "deb_outer");
    var code: [16]u8 = undefined;
    try testing.expect(h.ctrl.read(stop.parent, at, &code) < code.len);
}

test "engine: a crash dump written of a program at an exception opens at it, and at a breakpoint at its thread" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(null_read);
    const live = try h.run(&.{});
    const folder = try h.absolute(try h.arena().print(".zig-cache/tmp/{s}", .{h.tmp.sub_path}));
    const path = try h.arena().print("{s}/written.dmp", .{folder});
    const msg: engine.Msg = .{ .kind = .write_crash_dump, .path = path, .entity = live.entity, .parent = live.parent };
    try testing.expectEqualStrings(path, (try h.waitKind(try h.push(msg), .crash_dump_written)).string);
    // never over a file
    const no = try h.waitKind(try h.push(msg), .@"error");
    try testing.expect(std.mem.endsWith(u8, no.string, "written.dmp could not be written: a file of that name exists"));
    try killAll(&h);
    // nor of what is gone, of which no file is left
    var gone = msg;
    gone.path = try h.arena().print("{s}/gone.dmp", .{folder});
    _ = try h.waitKind(try h.push(gone), .@"error");
    try testing.expectError(error.FileNotFound, h.tmp.dir.access(testing.io, "gone.dmp", .{}));

    const stop = try open(&h, path);
    try testing.expectEqual(engine.EventCause.interrupted_by_exception, stop.cause);
    try testing.expectEqual(live.exception_code, stop.exception_code);
    try testing.expectEqual(live.exception_kind, stop.exception_kind);
    try testing.expectEqual(live.vaddr_rng.min, stop.vaddr_rng.min);
    try testing.expectEqual(live.rip_vaddr, stop.rip_vaddr);
    try killAll(&h);

    // all the memory, at a breakpoint
    const src = harness.c_program.src;
    try h.launch(harness.c_program);
    const at = try h.run(&.{.{ .file_path = try h.absolute(src), .line = try harness.markedLine(src, "inner_body") }});
    const full = try h.arena().print("{s}/full.dmp", .{folder});
    _ = try h.waitKind(try h.push(.{ .kind = .write_crash_dump, .path = full, .entity = at.entity, .parent = at.parent, .full_memory = true }), .crash_dump_written);
    const regs = try h.ctrl.regBlock(at.entity);
    var page: [64]u8 = undefined;
    try testing.expectEqual(64, h.ctrl.read(at.parent, regs.rsp & ~@as(u64, 0xfff), &page));
    try killAll(&h);
    const dump = try open(&h, full);
    try testing.expectEqual(engine.EventCause.interrupted_by_trap, dump.cause);
    try testing.expectEqual(at.rip_vaddr, dump.rip_vaddr);
    var same: [64]u8 = undefined;
    try testing.expectEqual(64, h.ctrl.read(dump.parent, regs.rsp & ~@as(u64, 0xfff), &same));
    try testing.expectEqualSlices(u8, &page, &same);
}

test "engine: a file that is no crash dump is an error" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const stop = try open(&h, try h.absolute(null_read.src));
    try testing.expectEqual(engine.EventCause.finished, stop.cause);
    try testing.expectEqual(0, processCount(&h));
    _ = try open(&h, "there/is/none.dmp");
    var n: usize = 0;
    for (h.seen.items) |e| if (e.kind == .@"error") {
        n += 1;
        try testing.expect(std.mem.find(u8, e.string, "could not be opened") != null);
    };
    try testing.expectEqual(2, n);
}

test "engine: a crash dump's module that is gone is fetched from a symbol server when it is read" {
    const io = testing.io;
    var server: fake.Server = undefined;
    var body_arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer body_arena.deinit();
    const cwd = std.Io.Dir.cwd();
    try server.start("/s/gone.exe/*/gone.exe", try cwd.readFileAlloc(io, harness.c_program.exe, body_arena.allocator(), .limited(64 << 20)));
    defer server.deinit();
    var h: Harness = undefined;
    try h.initWith(.{ .path = &.{try server.url(body_arena.allocator(), "s")} });
    defer h.deinit();
    const copy = try h.arena().print(".zig-cache/tmp/{s}/gone.exe", .{h.tmp.sub_path});
    const src = harness.c_program.src;
    try launchCopy(&h, copy);
    const live = try h.run(&.{.{ .file_path = try h.absolute(src), .line = try harness.markedLine(src, "inner_body") }});
    const live_stack = try stackOf(&h, live.entity);
    const at = try h.procedureVaddr(live.parent, live.rip_vaddr, "deb_outer");
    var want: [16]u8 = undefined;
    try testing.expectEqual(want.len, h.ctrl.read(live.parent, at, &want));
    const path = try write(&h, live, "gone.dmp", .{ .thread = live.entity, .exception = .{ .code = 0x80000003, .address = live.rip_vaddr } });
    try killAll(&h);
    try cwd.deleteFile(io, copy);

    // opened twice: fetched as it is read, then found in the cache
    for (0..2) |round| {
        const stop = try open(&h, path);
        try testing.expectEqual(live.rip_vaddr, stop.rip_vaddr);
        var code: [16]u8 = undefined;
        const end = deadline(&h);
        if (round == 0) try testing.expect(h.ctrl.read(stop.parent, at, &code) < code.len);
        while (h.ctrl.read(stop.parent, at, &code) < code.len) {
            try testing.expect(round == 0 and h.ctrl.cache.nowUs() < end);
            try io.sleep(.fromMilliseconds(5), .awake);
        }
        try testing.expectEqualSlices(u8, &want, &code);
        try testing.expect(h.ctrl.waitIdle(harness.deadline_ms * std.time.ns_per_ms));
        try testing.expectEqualSlices(u64, live_stack, try stackOf(&h, stop.entity));
        _ = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = stop.parent }));
    }
    server.mutex.lockUncancelable(io);
    defer server.mutex.unlock(io);
    var asked: usize = 0;
    for (server.asked.items) |p| if (std.mem.startsWith(u8, p, "/s/gone.exe/")) {
        asked += 1;
    };
    try testing.expectEqual(1, asked);
}
