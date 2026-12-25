//! Tests: symbol stores' entries, fetches from a server on the loopback in
//! the order of the symbol path, and a missing PDB fetched into the cache
//! and converted when its key loads (#387). Nothing is downloaded from
//! elsewhere.

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const info = @import("../__root__.zig");
const harness = @import("harness.zig");
const fake = @import("fake_symbol_server.zig");

const testing = std.testing;
const Io = std.Io;
const symbols = info.symbols;
const artifact = rstd.artifact;

const guid = [16]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };
const entry_folder = "x.pdb/0403020106050807090A0B0C0D0E0F101a";
const entry = entry_folder ++ "/x.pdb";
const compressed_entry = entry_folder ++ "/x.pd_";

test "symbols: a PDB's entry in a store, as the reference names it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(entry, try symbols.storeEntry(arena.allocator(), "x.pdb", guid, 0x1a));
    try testing.expect(symbols.isServer("HTTPS://example.invalid/s"));
    try testing.expect(!symbols.isServer("C:/symbols"));
}

test "symbols: the folders' entries, then the cache's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: symbols.Symbols = try .init(testing.allocator, testing.io, "C:\\cache\\symbols\\");
    defer s.deinit();
    try s.set(.{ .path = &.{ "https://example.invalid/s", "D:\\store\\", " E:/other " } });
    const p = try s.places(a, "x.pdb", guid, 0x1a);
    try testing.expectEqual(@as(usize, 2), p.folders.len);
    try testing.expectEqualStrings("D:/store/" ++ entry, p.folders[0]);
    try testing.expectEqualStrings("E:/other/" ++ entry, p.folders[1]);
    try testing.expectEqualStrings("C:/cache/symbols/" ++ entry, p.cache);
    try testing.expect(p.download);
    try s.set(.{ .download = false });
    try testing.expect(!(try s.places(a, "x.pdb", guid, 0x1a)).download);
    try testing.expectEqual(@as(usize, 0), (try s.places(a, "", guid, 0x1a)).folders.len);
}

test "symbols: an image's entry in a store, by its time stamp and size" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: symbols.Symbols = try .init(testing.allocator, testing.io, "C:/cache");
    defer s.deinit();
    try s.set(.{ .path = &.{ "https://example.invalid/s", "D:/store" } });
    const p = try s.imagePlaces(a, "y.dll", 0x5ab38b, 0x1f6000);
    try testing.expectEqualStrings("D:/store/y.dll/005AB38B1f6000/y.dll", p.folders[0]);
    try testing.expectEqualStrings("C:/cache/y.dll/005AB38B1f6000/y.dll", p.cache);
    try testing.expect(p.download);
    // a dump may name anything
    for ([_][]const u8{ "", ".", "..", "../y.dll", "c:y.dll" }) |name| {
        const none = try s.imagePlaces(a, name, 1, 1);
        try testing.expectEqual(@as(usize, 0), none.folders.len + none.cache.len);
        try testing.expect(!none.download);
    }
}

test "symbols: a fetch tries the servers in order, writes the file whole, and is not asked again" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const body = "not a real PDB, served by the test";
    var server: fake.Server = undefined;
    try server.start("/good/" ++ entry, body);
    defer server.deinit();

    const cache = try a.print(".zig-cache/tmp/{s}/symbols", .{tmp.sub_path});
    var s: symbols.Symbols = try .init(testing.allocator, testing.io, cache);
    defer s.deinit();
    s.proxy = .none;
    try s.set(.{ .path = &.{ try server.url(a, "bad"), "C:/no/such/folder", try server.url(a, "good/") } });
    const p = try s.places(a, "x.pdb", guid, 0x1a);
    try testing.expect(try s.fetch(p.cache, null));
    try testing.expectEqualStrings(body, try Io.Dir.cwd().readFileAlloc(testing.io, p.cache, a, .limited(1024)));
    // each server for the file, then for it compressed
    try testing.expectEqual(@as(usize, 3), server.count());
    try testing.expectEqualStrings("/bad/" ++ entry, server.asked.items[0]);
    try testing.expectEqualStrings("/bad/" ++ compressed_entry, server.asked.items[1]);
    try testing.expectEqualStrings("/good/" ++ entry, server.asked.items[2]);
    try expectNoPartial(a, p.cache);

    // a PDB no server has: asked once
    const other = try s.places(a, "y.pdb", guid, 1);
    try testing.expect(!try s.fetch(other.cache, null));
    try testing.expectEqual(@as(usize, 7), server.count());
    try testing.expect(!try s.fetch(other.cache, null));
    try testing.expectEqual(@as(usize, 7), server.count());
    try testing.expectError(error.FileNotFound, Io.Dir.cwd().statFile(testing.io, other.cache, .{}));

    // a file outside the cache, and downloads off: never asked
    try testing.expect(!try s.fetch("C:/elsewhere/" ++ entry, null));
    try s.set(.{ .download = false, .path = &.{try server.url(a, "good")} });
    try testing.expect(!try s.fetch(try std.mem.concat(a, u8, &.{ cache, "/z.pdb/1/z.pdb" }), null));
    try testing.expectEqual(@as(usize, 7), server.count());

    // asked for by hand (Download Debug Info): fetched once though downloads are off
    try testing.expect(try s.ask(p.cache));
    try testing.expect(try s.fetch(p.cache, null));
    try testing.expectEqual(@as(usize, 8), server.count());
    try testing.expect(!try s.fetch(p.cache, null));
    try testing.expectEqual(@as(usize, 8), server.count());
    try testing.expect(!try s.ask("C:/elsewhere/" ++ entry));
}

fn expectNoPartial(a: std.mem.Allocator, path: []const u8) !void {
    for ([_][]const u8{ ".download", ".download_" }) |end| {
        try testing.expectError(error.FileNotFound, Io.Dir.cwd().statFile(testing.io, try std.mem.concat(a, u8, &.{ path, end }), .{}));
    }
}

test "symbols: a file kept compressed by a server or a folder, and one a folder points to" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // "debug info, debug info, debug info, debug info", as `makecab` writes it
    const hex = "4d534346000000005c000000000000002c0000000000000003010100010000000000000042000000010001002e000000000000000000985ddab82000612e7064620003fa431912002e00434b4b494d2a4d57c8cc4bcbd75120cc0600";
    const body = "debug info, debug info, debug info, debug info";
    const cabinet = try std.fmt.hexToBytes(try a.alloc(u8, hex.len / 2), hex);
    var server: fake.Server = undefined;
    try server.start("/s/" ++ compressed_entry, cabinet);
    defer server.deinit();
    const base = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    var s: symbols.Symbols = try .init(testing.allocator, testing.io, try a.print("{s}/cache", .{base}));
    defer s.deinit();
    s.proxy = .none;
    try s.set(.{ .path = &.{try server.url(a, "s")} });
    const cache = (try s.places(a, "x.pdb", guid, 0x1a)).cache;
    try testing.expect(try s.fetch(cache, null));
    try testing.expectEqualStrings(body, try Io.Dir.cwd().readFileAlloc(testing.io, cache, a, .limited(1024)));
    try expectNoPartial(a, cache);

    // a folder's, with downloads off and no server asked
    try Io.Dir.cwd().deleteFile(testing.io, cache);
    try tmp.dir.createDirPath(testing.io, "store/" ++ entry_folder);
    try s.set(.{ .download = false, .path = &.{ try a.print("{s}/store", .{base}), try server.url(a, "s") } });
    try testing.expect(!(try s.places(a, "x.pdb", guid, 0x1a)).download);
    try testing.expect(!try s.wants(cache));
    try testing.expect(!try s.fetch(cache, null));
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "store/" ++ compressed_entry, .data = cabinet });
    try testing.expect((try s.places(a, "x.pdb", guid, 0x1a)).download);
    try testing.expect(try s.wants(cache));
    try testing.expect(try s.fetch(cache, null));
    try testing.expectEqualStrings(body, try Io.Dir.cwd().readFileAlloc(testing.io, cache, a, .limited(1024)));
    try testing.expectEqual(@as(usize, 2), server.count());
    // one that is damaged leaves nothing
    try Io.Dir.cwd().deleteFile(testing.io, cache);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "store/" ++ compressed_entry, .data = "none" });
    try testing.expect(!try s.fetch(cache, null));
    try testing.expectError(error.FileNotFound, Io.Dir.cwd().statFile(testing.io, cache, .{}));
    try expectNoPartial(a, cache);

    // a pointer to the file
    const ptr = "store/" ++ entry_folder ++ "/file.ptr";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = ptr, .data = "PATH:C:\\built\\x.pdb\r\n" });
    const p = try s.places(a, "x.pdb", guid, 0x1a);
    try testing.expectEqual(@as(usize, 2), p.folders.len);
    try testing.expectEqualStrings("C:/built/x.pdb", p.folders[1]);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = ptr, .data = "MSG: ask someone" });
    try testing.expectEqual(@as(usize, 1), (try s.places(a, "x.pdb", guid, 0x1a)).folders.len);
}

test "symbols: _NT_SYMBOL_PATH's servers and folders, Microsoft's server last" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try symbols.fromNtSymbolPath(a, "srv*C:\\sym*https://example.invalid/s; D:\\local ;cache*E:\\c");
    try testing.expectEqual(@as(usize, 5), got.len);
    try testing.expectEqualStrings("C:\\sym", got[0]);
    try testing.expectEqualStrings("https://example.invalid/s", got[1]);
    try testing.expectEqualStrings("D:\\local", got[2]);
    try testing.expectEqualStrings("E:\\c", got[3]);
    try testing.expectEqualStrings(symbols.microsoft, got[4]);
    const ms = try symbols.fromNtSymbolPath(a, "SRV*" ++ symbols.microsoft);
    try testing.expectEqual(@as(usize, 1), ms.len);
}

test "symbols: a module's missing PDB is fetched into the cache when its key loads, then converted" {
    var h: harness.Harness = undefined;
    try h.init();
    defer h.deinit();
    const a = h.arena();
    var server: fake.Server = undefined;
    try server.start("/s/" ++ entry, bins.prog_c_pdb);
    defer server.deinit();
    h.di.deinit();
    h.di = try h.newCache(try h.path("symbols"));
    const s = if (h.di.symbols) |*p| p else return error.TestUnexpectedResult;
    s.proxy = .none;
    try s.set(.{ .path = &.{try server.url(a, "s")} });

    const p = try s.places(a, "x.pdb", guid, 0x1a);
    const key = try h.di.keyFromPathTimestamp(p.cache, 0);
    try h.di.open(key);
    {
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        try harness.expectMain(try h.load(&access, key));
    }
    const events = try h.di.takeEvents(a);
    try testing.expectEqual(1, h.count(events, .download_started));
    try testing.expectEqual(1, h.count(events, .download_ended));
    try testing.expectEqual(0, h.count(events, .download_failed));
    try testing.expectEqual(1, h.count(events, .conversion_ended));
    try testing.expectEqual(@as(usize, 1), server.count());
}
