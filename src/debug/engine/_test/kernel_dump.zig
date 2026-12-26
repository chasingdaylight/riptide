//! Kernel dumps opened (#767). A real one is had only by a crash, so these
//! are made here, of the tests' own stopped programs: the memory of one at
//! its own addresses, as if it were a driver.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const dumps = @import("crash_dump.zig");
const fake = @import("../../info/_test/fake_symbol_server.zig");

const testing = std.testing;
const Harness = harness.Harness;
const Event = engine.Event;
const Writer = rstd.kerneldump.Writer;
const RegBlock = rstd.arch.x64.RegBlock;
const page_size = 4096;

const src = harness.c_program.src;
const parameters: [4]u64 = .{ 0xffff_a000_0000_0008, 2, 0, 0xffff_f801_2345_6789 };
/// An image that no machine has.
const kernel: Writer.Module = .{ .base = 0xffff_f800_0100_0000, .size = 0x9000, .path = "\\SystemRoot\\system32\\riptide_no_kernel.exe", .time_date_stamp = 1 };
const other_rip = 0xffff_f800_0100_4321;

/// What the program was as it stopped.
const Live = struct {
    stop: Event,
    regs: RegBlock,
    stack: []const u64,
    module: rstd.demon.Range,
    path: []const u8,
    /// Its stack from the page of `rsp` on.
    top: u64,
    bytes: []const u8,
};

fn stopLive(h: *Harness) !Live {
    try h.launch(harness.c_program);
    const stop = try h.run(&.{.{ .file_path = try h.absolute(src), .line = try harness.markedLine(src, "inner_body") }});
    var out: Live = .{ .stop = stop, .regs = try h.ctrl.regBlock(stop.entity), .stack = try dumps.stackOf(h, stop.entity), .module = .{}, .path = "", .top = 0, .bytes = "" };
    {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const p = store.fromHandle(stop.parent) orelse return error.NoProcess;
        const m = p.moduleFromVaddr(stop.rip_vaddr) orelse return error.NoModule;
        out.module = m.vaddr_range;
        out.path = try h.arena().dupe(u8, m.string);
    }
    out.top = std.mem.alignBackward(u64, out.regs.rsp, page_size);
    const stack = try h.arena().alloc(u8, 16 * page_size);
    var n: usize = 0;
    while (n < stack.len and h.ctrl.read(stop.parent, out.top + n, stack[n..][0..page_size]) == page_size) n += page_size;
    out.bytes = stack[0..n];
    return out;
}

/// The program as a module of a machine; `path` is its image's.
fn moduleOf(h: *Harness, live: *const Live, path: []const u8) !Writer.Module {
    const data = try std.Io.Dir.cwd().readFileAlloc(testing.io, harness.c_program.exe, h.arena(), .limited(64 << 20));
    const info: rstd.pe.BinInfo = try .init(h.arena(), data);
    return .{ .base = live.module.min, .size = @intCast(live.module.len()), .path = path, .time_date_stamp = info.timestamp };
}

fn save(h: *Harness, name: []const u8, data: []const u8) ![]const u8 {
    try h.tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = data });
    return h.absolute(try h.arena().print(".zig-cache/tmp/{s}/{s}", .{ h.tmp.sub_path, name }));
}

fn expectStop(stop: Event, want: *const Live) !void {
    try testing.expect(engine.isDump(stop.entity) and engine.isDump(stop.parent));
    try testing.expectEqual(engine.EventCause.interrupted_by_bug_check, stop.cause);
    try testing.expectEqual(0xd1, stop.exception_code);
    try testing.expectEqualStrings("Stopped by bug check 0xd1 (DRIVER_IRQL_NOT_LESS_OR_EQUAL) with 0xffffa00000000008, 0x2, 0x0, 0xfffff80123456789", stop.string);
    try testing.expectEqual(want.regs.rip, stop.rip_vaddr);
}

/// Whether the call stack at `stop` is the program's, down to the first
/// frame out of it: the dump has no system modules.
fn sameStack(h: *Harness, stop: Event, live: *const Live) !bool {
    const own = for (live.stack, 0..) |ip, i| {
        if (ip < live.module.min or ip >= live.module.max) break i;
    } else live.stack.len;
    try testing.expect(own > 4);
    return std.mem.eql(u64, live.stack[0 .. own + 1], try dumps.stackOf(h, stop.entity));
}

test "engine: a kernel dump has the processors, the memory, the call stack and the bug check" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const live = try stopLive(&h);
    const text = "{r} {v} {deb_counter}";
    const want = try dumps.values(&h, live.stop, text);

    var w: Writer = try .init(h.arena(), 4);
    w.header.bug_check_code = 0xd1;
    w.header.bug_check_parameters = parameters;
    var at = live.module.min;
    while (at < live.module.max) : (at += page_size) {
        var page: [page_size]u8 = undefined;
        if (h.ctrl.read(live.stop.parent, at, &page) == page.len) try w.put(at, &page);
    }
    try w.put(live.top, live.bytes);
    try w.put(parameters[0], "a kernel's own");
    const contexts = [_][rstd.arch.x64.wincontext.size]u8{ Writer.contextAt(other_rip, 0xffff_8000_0001_5e00), Writer.contextOf(&live.regs) };
    try w.machine(&.{ kernel, try moduleOf(&h, &live, try h.arena().print("\\??\\{s}", .{live.path})) }, &.{
        .{ .context = &contexts[0], .stack = .{ .min = 0xffff_8000_0001_0000, .max = 0xffff_8000_0001_6000 } },
        .{ .context = &contexts[1], .stack = .{ .min = live.top, .max = live.top + live.bytes.len } },
    });
    // the second made the bug check
    @memcpy(w.header.context_record[0..contexts[1].len], &contexts[1]);
    const files = [_][]const u8{ try save(&h, "bitmap.dmp", try w.finish(.bitmap)), try save(&h, "full.dmp", try w.finish(.runs)) };
    try dumps.killAll(&h);

    for (files) |path| {
        h.seen.clearRetainingCapacity();
        const stop = try dumps.open(&h, path);
        try expectStop(stop, &live);
        try testing.expect(try sameStack(&h, stop, &live));
        const place = try h.lineOf(stop.parent, stop.rip_vaddr);
        try harness.expectFileIs(place.file, src);
        try testing.expectEqual(try harness.markedLine(src, "inner_body"), place.line);
        try testing.expectEqualStrings(want, try dumps.values(&h, stop, text));
        const regs = try h.ctrl.regBlock(stop.entity);
        try testing.expectEqual(live.regs.rsp, regs.rsp);
        try testing.expectEqual(live.regs.rbx, regs.rbx);

        // the kernel's half reads, by the evaluator too, and what is not there does not
        const end = h.ctrl.cache.nowUs() + harness.deadline_ms * 1000;
        const s = try engine.memory.slice(h.ctrl, h.arena(), stop.parent, parameters[0], parameters[0] + 14, true, end);
        try testing.expect(!s.any_byte_bad);
        try testing.expectEqualStrings("a kernel's own", s.data);
        try testing.expectEqualStrings("'a'\n", try dumps.values(&h, stop, "{*(char *)0xffffa00000000008}"));
        const none = try engine.memory.slice(h.ctrl, h.arena(), stop.parent, 0xffff_c000_0000_0000, 0xffff_c000_0100_0000, true, end);
        try testing.expect(std.mem.allEqual(u64, none.byte_bad_flags, std.math.maxInt(u64)));

        // both processors, and the modules by this machine's paths
        var names: usize = 0;
        for (h.seen.items) |e| switch (e.kind) {
            .thread_name => {
                try testing.expectEqualStrings(if (e.entity.eql(stop.entity)) "Processor 1" else "Processor 0", e.string);
                names += 1;
            },
            .new_module => if (e.vaddr_rng.min == kernel.base) {
                try testing.expect(std.ascii.endsWithIgnoreCase(e.string, "/system32/riptide_no_kernel.exe"));
                try testing.expect(std.mem.startsWith(u8, e.string[1..], ":/"));
            } else {
                try testing.expectEqualStrings(live.path, e.string);
            },
            else => {},
        };
        try testing.expectEqual(2, names);

        // it neither changes nor runs
        try testing.expect(!h.ctrl.processWrite(stop.parent, regs.rsp, "\x00"));
        try testing.expect(!try h.ctrl.threadWriteRegs(stop.entity, &regs));
        _ = try h.waitStopped(try h.push(.{ .kind = .single_step, .entity = stop.entity, .parent = stop.parent }));
        try testing.expectEqual(live.regs.rip, (try h.ctrl.regBlock(stop.entity)).rip);
        _ = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = stop.parent }));
        var gone: [1]u8 = undefined;
        try testing.expectEqual(0, h.ctrl.read(stop.parent, regs.rsp, &gone));
    }
}

test "engine: a small kernel dump takes its drivers' code and PDBs from their images, here or fetched" {
    const io = testing.io;
    var body_arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer body_arena.deinit();
    const cwd = std.Io.Dir.cwd();
    const image = try cwd.readFileAlloc(io, harness.c_program.exe, body_arena.allocator(), .limited(64 << 20));
    var server: fake.Server = undefined;
    try server.start("/s/riptide_gone.sys/*/riptide_gone.sys", image);
    defer server.deinit();
    var h: Harness = undefined;
    try h.initWith(.{ .path = &.{try server.url(body_arena.allocator(), "s")} });
    defer h.deinit();
    const live = try stopLive(&h);

    var w: Writer = try .init(h.arena(), 4);
    w.header.bug_check_code = 0xd1;
    w.header.bug_check_parameters = parameters;
    const context = Writer.contextOf(&live.regs);
    const small = try w.finishSmall(.{
        .context = &context,
        .processor = 3,
        .stack = .{ .vaddr = live.top, .data = live.bytes },
        .modules = &.{ kernel, try moduleOf(&h, &live, "riptide_gone.sys") },
        .thread = 0xffff_a000_0001_0000,
        .process = 0xffff_a000_0002_0000,
    });
    const path = try save(&h, "small.dmp", small);
    try dumps.killAll(&h);
    // launching asks for system modules
    const before = server.count();

    // nothing is asked for as it opens: a call stack asks for what it goes through
    const stop = try dumps.open(&h, path);
    try expectStop(stop, &live);
    try testing.expectEqual(before, server.count());
    const end = h.ctrl.cache.nowUs() + harness.deadline_ms * 1000;
    while (!try sameStack(&h, stop, &live)) {
        try testing.expect(h.ctrl.cache.nowUs() < end);
        try io.sleep(.fromMilliseconds(5), .awake);
    }
    const pdb = try h.arena().print("/s/{s}/", .{std.Io.Dir.path.stem(harness.c_program.exe)});
    while (!asked(&server, pdb[0 .. pdb.len - 1])) {
        try testing.expect(h.ctrl.cache.nowUs() < end);
        try io.sleep(.fromMilliseconds(5), .awake);
    }
    _ = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = stop.parent }));

    // the image beside the dump, and the PDB it names
    const exe = harness.c_program.exe;
    const pdb_path = try h.arena().print("{s}.pdb", .{exe[0 .. exe.len - ".exe".len]});
    try cwd.copyFile(pdb_path, h.tmp.dir, std.Io.Dir.path.basename(pdb_path), io, .{});
    try h.tmp.dir.writeFile(io, .{ .sub_path = "riptide_gone.sys", .data = image });
    const beside = try dumps.open(&h, path);
    try testing.expect(try sameStack(&h, beside, &live));
    try testing.expectEqual(try harness.markedLine(src, "inner_body"), (try h.lineOf(beside.parent, beside.rip_vaddr)).line);
}

fn asked(server: *fake.Server, start: []const u8) bool {
    server.mutex.lockUncancelable(testing.io);
    defer server.mutex.unlock(testing.io);
    for (server.asked.items) |p| if (std.mem.startsWith(u8, p, start)) return true;
    return false;
}

test "engine: a kernel dump that cannot be read says why" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    var w: Writer = try .init(h.arena(), 4);
    try w.put(0x1000, "a page");
    const whole = try w.finish(.bitmap);
    const Case = struct { []const u8, []const u8 };
    var cases: [4]Case = undefined;
    cases[0] = .{ whole[0..0x1000], "it is cut short" };
    const changes = [_]struct { usize, []const u8, []const u8 }{
        .{ @offsetOf(rstd.kerneldump.format.Header, "dump_type"), &.{2}, "a kernel dump of its kind cannot be read" },
        .{ @offsetOf(rstd.kerneldump.format.Header, "machine_image_type"), &.{ 0x64, 0xaa }, "only kernel dumps of x64 machines can be debugged currently" },
        .{ @sizeOf(rstd.kerneldump.format.Header), "none", "it does not say which memory it has" },
    };
    for (cases[1..], changes) |*d, c| {
        const copy = try h.arena().dupe(u8, whole);
        @memcpy(copy[c[0]..][0..c[1].len], c[1]);
        d.* = .{ copy, c[2] };
    }
    for (cases) |c| {
        h.seen.clearRetainingCapacity();
        const id = try h.push(.{ .kind = .open_crash_dump, .path = try save(&h, "bad.dmp", c[0]) });
        const e = try h.waitKind(id, .@"error");
        try testing.expectEqualStrings(try h.arena().print("The crash dump bad.dmp could not be opened: {s}", .{c[1]}), e.string);
        try testing.expectEqual(0, h.countSeen(.new_proc));
    }
}
