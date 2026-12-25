const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");
const Manifest = @import("../Manifest.zig");
const Store = @import("../Store.zig");

const testing = std.testing;
const io = testing.io;
const Allocator = std.mem.Allocator;

/// A server's manifest for a download of `data`, at `version`.
fn manifestText(arena: Allocator, version: []const u8, data: []const u8, format: []const u8, command: []const u8) ![]const u8 {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &hash, .{});
    return arena.print(
        \\package:
        \\{{
        \\  name: "fake"
        \\  version: "{s}"
        \\  title: "Fake"
        \\  license: "MIT"
        \\  riptide: "0.1.0"
        \\  download:
        \\  {{
        \\    platform: "x86_64-windows"
        \\    url: "https://example.com/fake/{s}/fake.{s}"
        \\    sha256: "{s}"
        \\    size: {d}
        \\    format: "{s}"
        \\  }}
        \\  language_server: {{ language: "fake", file_endings: {{ "fk" }}, command: "{s}" }}
        \\}}
        \\
    , .{ version, version, format, &std.fmt.bytesToHex(hash, .lower), data.len, format, command });
}

/// A ZIP archive holding the files `entries` name, with their contents.
fn zipOf(arena: Allocator, entries: []const [2][]const u8) ![]const u8 {
    var archive: rstd.zip.Archive = .init(arena);
    for (entries) |e| try archive.add(e[0], e[1]);
    return archive.finish();
}

fn readOk(arena: Allocator, text: []const u8) !Manifest {
    return switch (try Manifest.read(arena, text)) {
        .ok => |m| m,
        .bad => |p| {
            std.debug.print("{s}\n", .{p.message});
            return error.TestUnexpectedResult;
        },
    };
}

test "install, list, update and remove" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "store");
    var root = try tmp.dir.openDir(io, "store", .{ .iterate = true });
    defer root.close(io);
    try testing.expectEqual(0, (try Store.list(a, io, root)).len);

    const zip1 = try zipOf(a, &.{ .{ "bin/fake.exe", "not a program" }, .{ "LICENSE", "MIT" } });
    try tmp.dir.writeFile(io, .{ .sub_path = "fake-1.zip", .data = zip1 });
    const text1 = try manifestText(a, "1.0.0", zip1, "zip", "bin/fake.exe");
    const m1 = try readOk(a, text1);
    try Store.install(a, io, root, &m1, text1, "x86_64-windows", tmp.dir, "fake-1.zip");
    var installed = try Store.list(a, io, root);
    try testing.expectEqual(1, installed.len);
    try testing.expectEqualStrings("fake/1.0.0", installed[0].path);
    try testing.expectEqualStrings("1.0.0", installed[0].manifest.version_text);
    var buf: [32]u8 = undefined;
    try testing.expectEqualStrings("not a program", try root.readFile(io, "fake/1.0.0/bin/fake.exe", &buf));
    const found = Store.serverFor(installed, "fake") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("fake", found.manifest.name);
    try testing.expect(Store.serverFor(installed, "zig") == null);

    // an update replaces the version installed
    const zip2 = try zipOf(a, &.{.{ "bin/fake.exe", "not a program either" }});
    try tmp.dir.writeFile(io, .{ .sub_path = "fake-2.zip", .data = zip2 });
    const text2 = try manifestText(a, "2.0.0", zip2, "zip", "bin/fake.exe");
    const m2 = try readOk(a, text2);
    try Store.install(a, io, root, &m2, text2, "x86_64-windows", tmp.dir, "fake-2.zip");
    installed = try Store.list(a, io, root);
    try testing.expectEqual(1, installed.len);
    try testing.expectEqualStrings("fake/2.0.0", installed[0].path);
    try testing.expectError(error.FileNotFound, root.statFile(io, "fake/1.0.0", .{}));

    // a file of it held open, as a running program's is: nothing of it goes
    if (sysinfo.target.os.tag == .windows) {
        const held = try root.openFile(io, "fake/2.0.0/bin/fake.exe", .{});
        defer held.close(io);
        try testing.expectError(error.InUse, Store.remove(a, io, root, "fake"));
        try testing.expectError(error.InUse, Store.install(a, io, root, &m1, text1, "x86_64-windows", tmp.dir, "fake-1.zip"));
        installed = try Store.list(a, io, root);
        try testing.expectEqual(1, installed.len);
        try testing.expectEqualStrings("fake/2.0.0", installed[0].path);
        _ = try root.statFile(io, "fake/2.0.0/bin/fake.exe", .{});
    }

    try Store.remove(a, io, root, "fake");
    try testing.expectEqual(0, (try Store.list(a, io, root)).len);
}

test "a download that is not the manifest's leaves nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "store");
    var root = try tmp.dir.openDir(io, "store", .{ .iterate = true });
    defer root.close(io);
    const zip = try zipOf(a, &.{.{ "fake.exe", "not a program" }});
    const text = try manifestText(a, "1.0.0", zip, "zip", "fake.exe");
    const m = try readOk(a, text);

    // another file of the same size
    var other = try a.dupe(u8, zip);
    other[other.len - 1] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "other.zip", .data = other });
    try testing.expectError(error.WrongHash, Store.install(a, io, root, &m, text, "x86_64-windows", tmp.dir, "other.zip"));
    // a longer one
    try tmp.dir.writeFile(io, .{ .sub_path = "longer.zip", .data = try std.mem.concat(a, u8, &.{ zip, "x" }) });
    try testing.expectError(error.WrongSize, Store.install(a, io, root, &m, text, "x86_64-windows", tmp.dir, "longer.zip"));
    try testing.expectError(error.NoDownload, Store.install(a, io, root, &m, text, "aarch64-windows", tmp.dir, "other.zip"));

    // the right file, without what the manifest names in it
    const text_missing = try manifestText(a, "1.0.0", zip, "zip", "bin/fake.exe");
    const m_missing = try readOk(a, text_missing);
    try tmp.dir.writeFile(io, .{ .sub_path = "fake.zip", .data = zip });
    try testing.expectError(error.Missing, Store.install(a, io, root, &m_missing, text_missing, "x86_64-windows", tmp.dir, "fake.zip"));
    // not an archive
    const not_zip = "not an archive";
    const text_not = try manifestText(a, "1.0.0", not_zip, "zip", "fake.exe");
    const m_not = try readOk(a, text_not);
    try tmp.dir.writeFile(io, .{ .sub_path = "not.zip", .data = not_zip });
    try testing.expectError(error.CannotUnpack, Store.install(a, io, root, &m_not, text_not, "x86_64-windows", tmp.dir, "not.zip"));

    var it = root.iterate();
    while (try it.next(io)) |e| {
        var sub = try root.openDir(io, e.name, .{ .iterate = true });
        defer sub.close(io);
        var inner = sub.iterate();
        try testing.expect(try inner.next(io) == null);
    }
    try testing.expectEqual(0, (try Store.list(a, io, root)).len);
}

test "a download kept as it is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "store");
    var root = try tmp.dir.openDir(io, "store", .{ .iterate = true });
    defer root.close(io);
    const data = "a file kept as it is";
    try tmp.dir.writeFile(io, .{ .sub_path = "downloaded", .data = data });
    const text = try manifestText(a, "1.0.0", data, "file", "fake.file");
    const m = try readOk(a, text);
    try Store.install(a, io, root, &m, text, "x86_64-windows", tmp.dir, "downloaded");
    var buf: [32]u8 = undefined;
    try testing.expectEqualStrings(data, try root.readFile(io, "fake/1.0.0/fake.file", &buf));
}
