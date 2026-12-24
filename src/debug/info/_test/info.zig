//! The debug-info cache on the C test program's PDB (never run), converted
//! by the converter `zig build test` builds (`harness.zig`).

const std = @import("std");
const rstd = @import("rstd");
const info = @import("../__root__.zig");
const harness = @import("harness.zig");
const producer = @import("../producer.zig");

const testing = std.testing;
const Io = std.Io;
const Key = info.Key;
const artifact = rstd.artifact;
const Harness = harness.Harness;
const mtime = harness.mtime;
const expectMain = harness.expectMain;
const deadline_ms = harness.deadline_ms;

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
    h.di = try h.newCache("");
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

test "info: an RDI of an older converter of ours is made again, one of the reference's is not" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const pdb = try h.writePdb("prog.pdb");
    const own = producer.name;
    for ([_][own.len]u8{ own.*, (own[0 .. own.len - 1] ++ "0").*, ("X" ++ own[1..]).* }, [_]usize{ 1, 1, 0 }, 0..) |by, conversions, i| {
        if (i != 0) {
            const data = try h.tmp.dir.readFileAlloc(testing.io, "prog.pdb.rdi", h.arena(), .unlimited);
            const at = std.mem.find(u8, data, own) orelse return error.TestUnexpectedResult;
            @memcpy(data[at..][0..own.len], &by);
            // which has the file mapped
            h.di.deinit();
            h.di = try h.newCache("");
            try h.tmp.dir.writeFile(testing.io, .{ .sub_path = "prog.pdb.rdi", .data = data });
        }
        const key = try h.di.keyFromPathTimestamp(pdb.path, pdb.timestamp);
        try h.di.open(key);
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        try expectMain(try h.load(&access, key));
        try testing.expectEqual(conversions, h.count(try h.di.takeEvents(h.arena()), .conversion_started));
    }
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
