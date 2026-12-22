//! The debug-info cache on the C test program's PDB (never run), converted
//! by the converter `zig build test` builds (`debug/_test/converter.zig`),
//! started without a window in a job that a watchdog ends after
//! `deadline_ms` and that ends it when closed.
// cspell:ignore rdis voff

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const build_options = @import("build_options");
const info = @import("../__root__.zig");

const testing = std.testing;
const Io = std.Io;
const DebugInfo = info.DebugInfo;
const Key = info.Key;
const artifact = rstd.artifact;
const job = rstd.windows.job;
const kernel32 = rstd.win32.kernel32;

/// How long a test may wait for its conversions.
const deadline_ms = 60_000;

const Harness = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    dir: []const u8,
    job: job.Job,
    stop: rstd.win32.foundation.HANDLE,
    watchdog: std.Thread,
    timed_out: std.atomic.Value(bool) = .init(false),
    di: *DebugInfo,

    fn init(h: *Harness) !void {
        h.arena_state = .init(testing.allocator);
        errdefer h.arena_state.deinit();
        h.tmp = testing.tmpDir(.{});
        errdefer h.tmp.cleanup();
        h.dir = try h.arena().print(".zig-cache/tmp/{s}", .{h.tmp.sub_path});
        h.job = try .create();
        errdefer h.job.close();
        h.stop = kernel32.CreateEventW(null, 1, 0, null) orelse return error.NoEvent;
        errdefer _ = kernel32.CloseHandle(h.stop);
        h.timed_out = .init(false);
        h.watchdog = try std.Thread.spawn(.{}, watch, .{h});
        errdefer h.endWatchdog();
        h.di = try h.newCache();
    }

    fn newCache(h: *Harness) !*DebugInfo {
        return DebugInfo.init(testing.allocator, testing.io, .{
            .converter = &.{build_options.converter_exe},
            .rdis_dir = try h.path("rdis"),
            .job = h.job.handle,
            .cpu_count = 4,
        });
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

    fn deinit(h: *Harness) void {
        h.di.deinit();
        h.endWatchdog();
        h.job.terminate(1);
        h.job.close();
        _ = kernel32.CloseHandle(h.stop);
        h.tmp.cleanup();
        h.arena_state.deinit();
    }

    fn arena(h: *Harness) std.mem.Allocator {
        return h.arena_state.allocator();
    }

    fn path(h: *Harness, name: []const u8) ![]const u8 {
        return Io.Dir.path.join(h.arena(), &.{ h.dir, name });
    }

    /// The C program's PDB written as `name`; its path and time stamp.
    fn writePdb(h: *Harness, name: []const u8) !struct { path: []const u8, timestamp: u64 } {
        try h.tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = bins.prog_c_pdb });
        const p = try h.path(name);
        return .{ .path = p, .timestamp = try mtime(p) };
    }

    /// The RDI of `key`, waited for until the deadline.
    fn load(h: *Harness, access: *artifact.Access, key: Key) !*const rstd.rdi.Parsed {
        const got = try h.di.rdiFromKey(access, key, true, h.di.nowUs() + deadline_ms * 1000);
        if (h.timed_out.load(.acquire)) std.debug.print("info test: the watchdog ended the conversion after {d} ms\n", .{deadline_ms});
        return got orelse error.NotLoaded;
    }

    /// How many events of `kind` came since the last call.
    fn count(h: *Harness, events: []const info.Event, kind: info.EventKind) usize {
        _ = h;
        var n: usize = 0;
        for (events) |e| {
            if (e.kind == kind) n += 1;
        }
        return n;
    }
};

fn mtime(path: []const u8) !u64 {
    const st = try Io.Dir.cwd().statFile(testing.io, path, .{});
    return info.timestampOf(st.mtime);
}

fn expectMain(p: *const rstd.rdi.Parsed) !void {
    const main = p.procedureFromName("main");
    try testing.expect(p.firstVoffFromProcedure(main) != 0);
}

test "info: a PDB is converted once, loaded, and loaded again without converting" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const pdb = try h.writePdb("prog.pdb");
    const key = try h.di.keyFromPathTimestamp(pdb.path, pdb.timestamp);
    try h.di.open(key);
    {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        try expectMain(try h.load(&access, key));
    }
    const events = try h.di.takeEvents(h.arena());
    try testing.expectEqual(1, h.count(events, .conversion_started));
    try testing.expectEqual(1, h.count(events, .conversion_ended));
    try testing.expectEqual(0, h.count(events, .conversion_failed));
    try testing.expectEqualStrings(try h.path("prog.pdb.rdi"), events[0].string);
    try testing.expectEqual(1, h.di.loadCount());
    h.di.close(key, false);
    try testing.expectEqual(0, h.di.loadCount());

    // a fresh cache finds the RDI beside the PDB up to date
    h.di.deinit();
    h.di = try h.newCache();
    const again = try h.di.keyFromPathTimestamp(pdb.path, pdb.timestamp);
    try testing.expect(again.eql(key));
    try h.di.open(again);
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    try expectMain(try h.load(&access, again));
    try testing.expectEqual(0, (try h.di.takeEvents(h.arena())).len);
}

test "info: a newer PDB is converted again, and the older key let go" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const pdb = try h.writePdb("prog.pdb");
    const old = try h.di.keyFromPathTimestamp(pdb.path, pdb.timestamp);
    try h.di.open(old);
    {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        _ = try h.load(&access, old);
    }
    _ = try h.di.takeEvents(h.arena());

    // the PDB made newer than its RDI
    const newer = try mtime(try h.path("prog.pdb.rdi")) + 2 * std.time.ns_per_s;
    {
        const f = try h.tmp.dir.openFile(testing.io, "prog.pdb", .{ .mode = .read_write });
        defer f.close(testing.io);
        try f.setTimestamps(testing.io, .{ .modify_timestamp = .{ .new = .fromNanoseconds(newer) } });
    }
    const new = try h.di.keyFromPathTimestamp(pdb.path, try mtime(pdb.path));
    try testing.expect(!new.eql(old));
    try h.di.open(new);
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    try expectMain(try h.load(&access, new));
    const events = try h.di.takeEvents(h.arena());
    try testing.expectEqual(1, h.count(events, .conversion_started));
    try testing.expectEqual(1, h.count(events, .conversion_ended));
    try testing.expectEqual(null, try h.di.rdiFromKey(&access, old, false, 0));
}

fn loadOn(h: *Harness, key: Key, ok: *bool) void {
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    ok.* = if (h.load(&access, key)) |_| true else |_| false;
}

test "info: two requests for one key convert once" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const pdb = try h.writePdb("prog.pdb");
    const key = try h.di.keyFromPathTimestamp(pdb.path, pdb.timestamp);
    try h.di.open(key);
    try h.di.open(key);
    var oks: [2]bool = .{ false, false };
    var threads: [2]std.Thread = undefined;
    for (&threads, &oks) |*t, *ok| t.* = try std.Thread.spawn(.{}, loadOn, .{ &h, key, ok });
    for (threads) |t| t.join();
    try testing.expect(oks[0] and oks[1]);
    const events = try h.di.takeEvents(h.arena());
    try testing.expectEqual(1, h.count(events, .conversion_started));
    // the first close leaves it open for the second opener
    h.di.close(key, false);
    try testing.expectEqual(1, h.di.loadCount());
    h.di.close(key, false);
    try testing.expectEqual(0, h.di.loadCount());
}

test "info: a search and a match find main" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const pdb = try h.writePdb("prog.pdb");
    const key = try h.di.keyFromPathTimestamp(pdb.path, pdb.timestamp);
    try h.di.open(key);
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const p = try h.load(&access, key);

    const items = try info.search.search(h.di, h.arena(), &access, .procedures, "main");
    var exact = false;
    for (items) |it| {
        try testing.expect(it.key.eql(key));
        if (std.mem.eql(u8, p.nameFromProcedure(p.element(.procedures, it.idx)), "main")) {
            exact = true;
            try testing.expectEqual(0, it.missed_size);
        }
    }
    try testing.expect(exact);
    try testing.expectEqual(0, items[0].missed_size);

    const m = try info.match.matchFromString(h.di, h.arena(), &access, "main", 0, 0, .{ .procedures = true }, key);
    try testing.expect(m.key.eql(key));
    try testing.expectEqual(rstd.rdi.SectionKind.procedures, m.section_kind);
    try testing.expectEqualStrings("main", p.nameFromProcedure(p.element(.procedures, m.idx)));
    const none = try info.match.matchFromString(h.di, h.arena(), &access, "no_such_procedure", 0, 0, .all_symbols, key);
    try testing.expectEqual(0, none.idx);
}

test "info: a missing PDB gives an event, not a hang" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const missing = try h.path("missing.pdb");
    const key = try h.di.keyFromPathTimestamp(missing, 0);
    try h.di.open(key);
    var access: artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const start = h.di.nowUs();
    try testing.expectEqual(null, try h.di.rdiFromKey(&access, key, true, start + deadline_ms * 1000));
    try testing.expect(h.di.nowUs() - start < deadline_ms * 1000);
    const events = try h.di.takeEvents(h.arena());
    try testing.expectEqual(1, h.count(events, .conversion_failed));
    try testing.expectEqual(0, h.count(events, .conversion_started));
}

test "info: thread counts by size, as the reference counts them" {
    const load = @import("../load.zig");
    try testing.expectEqual(1, load.threadCount(16, 1 << 20, true));
    try testing.expectEqual(2, load.threadCount(16, 100 << 20, true));
    try testing.expectEqual(1, load.threadCount(16, 100 << 20, false));
    try testing.expectEqual(8, load.threadCount(16, 2 << 30, true));
    try testing.expectEqual(4, load.threadCount(16, 2 << 30, false));
    try testing.expectEqual(1, load.maxThreads(1));
}
