const std = @import("std");
const rstd = @import("rstd");
const Cache = @import("../Cache.zig");
const Job = @import("../Job.zig");
const Store = @import("../Store.zig");
const fake_files = @import("fake_files.zig");
const git_repo = @import("../../project/_test/git_repo.zig");

const testing = std.testing;
const io = testing.io;
const Allocator = std.mem.Allocator;

const Files = fake_files.Files;
const fakeManifest = fake_files.fakeManifest;
const zls = fake_files.zls;

/// Runs `op` to its end.
fn runJob(places: Job.Places, files: *Files, op: Job.Op) !Job.Outcome {
    const job = try Job.start(testing.allocator, io, places, files.fetcher(), op, null);
    defer job.finish();
    const o = job.wait();
    return switch (o) {
        .done => |s| .{ .done = try testing.allocator.dupe(u8, s) },
        .failed => |s| .{ .failed = try testing.allocator.dupe(u8, s) },
    };
}

fn freeOutcome(o: Job.Outcome) void {
    switch (o) {
        .done, .failed => |s| testing.allocator.free(s),
    }
}

test "a job installs a package from its manifest and removes it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const local = try a.print(".zig-cache/tmp/{s}/local", .{tmp.sub_path});

    var archive: rstd.zip.Archive = .init(a);
    try archive.add("zls.exe", "not a program");
    const zip = try archive.finish();
    var files: Files = .{ .urls = &.{.{ "https://github.com/zigtools/zls/releases/download/0.17.1/zls-x86_64-windows.zip", zip }} };
    const text = try fakeManifest(a, zip);

    const o = try runJob(.{ .local = local }, &files, .{ .install = text });
    defer freeOutcome(o);
    try testing.expectEqualStrings("ZLS 0.17.1 installed", o.done);
    var root = try tmp.dir.openDir(io, "local/packages", .{ .iterate = true });
    defer root.close(io);
    const installed = try Store.list(a, io, root);
    try testing.expectEqual(1, installed.len);
    // the download is gone
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "local/downloads/zls-0.17.1", .{}));

    // a download that is not the manifest's
    var other: Files = .{ .urls = &.{.{ "https://github.com/zigtools/zls/releases/download/0.17.1/zls-x86_64-windows.zip", "other bytes" }} };
    const bad = try runJob(.{ .local = local }, &other, .{ .install = text });
    defer freeOutcome(bad);
    try testing.expect(std.mem.find(u8, bad.failed, "not the size") != null);
    var none: Files = .{ .urls = &.{} };
    const missing = try runJob(.{ .local = local }, &none, .{ .install = text });
    defer freeOutcome(missing);
    try testing.expect(std.mem.find(u8, missing.failed, "could not be downloaded") != null);

    const gone = try runJob(.{ .local = local }, &none, .{ .remove = "zls" });
    defer freeOutcome(gone);
    try testing.expectEqualStrings("zls removed", gone.done);
    const again = try runJob(.{ .local = local }, &none, .{ .remove = "zls" });
    defer freeOutcome(again);
    try testing.expectEqualStrings("zls is not installed", again.failed);
    try testing.expectEqual(0, (try Store.list(a, io, root)).len);
}

test "a job clones the index and fetches it again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const base = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.createDirPath(io, "repo/packages/zls");
    var repo = try tmp.dir.openDir(io, "repo", .{});
    defer repo.close(io);
    const repo_path = try a.print("{s}/repo", .{base});
    try git_repo.init(io, repo, repo_path, &.{.{ "packages/zls/0.17.1.riptide_package", zls }});
    const real = try tmp.dir.realPathFileAlloc(io, "repo", a);
    std.mem.replaceScalar(u8, real, '\\', '/');
    const address = try a.print("file:///{s}", .{real});
    const local = try a.print("{s}/local", .{base});
    var files: Files = .{ .urls = &.{} };

    const first = try runJob(.{ .local = local, .address = address }, &files, .refresh);
    defer freeOutcome(first);
    try testing.expectEqualStrings("The package index is up to date", first.done);
    var parent = try tmp.dir.openDir(io, "local", .{});
    defer parent.close(io);
    try testing.expectEqual(1, (try Cache.read(a, io, parent)).entries.len);

    // a second version, fetched by the refresh
    const v2 = try std.mem.replaceOwned(u8, a, zls, "version: \"0.17.1\"", "version: \"0.17.2\"");
    try repo.writeFile(io, .{ .sub_path = "packages/zls/0.17.2.riptide_package", .data = v2 });
    try git_repo.git(io, repo_path, &.{ "add", "-A" });
    try git_repo.git(io, repo_path, &.{ "commit", "-q", "-m", "second" });
    const second = try runJob(.{ .local = local, .address = address }, &files, .refresh);
    defer freeOutcome(second);
    try testing.expectEqualStrings("The package index is up to date", second.done);
    const index = try Cache.read(a, io, parent);
    try testing.expectEqual(2, index.entries.len);
    try testing.expectEqualStrings("zls/0.17.2.riptide_package", index.entries[1].path);
}

test "the index from the repository's archive" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var archive: rstd.zip.Archive = .init(a);
    try archive.add("riptide-pkgs-main/readme.md", "the index");
    try archive.add("riptide-pkgs-main/packages/zls/0.17.1.riptide_package", zls);
    try tmp.dir.writeFile(io, .{ .sub_path = "index.zip", .data = try archive.finish() });
    try Cache.fromArchive(a, io, tmp.dir, tmp.dir, "index.zip");
    const index = try Cache.read(a, io, tmp.dir);
    try testing.expectEqual(1, index.entries.len);
    try testing.expect(index.entries[0].result == .ok);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "index.partial", .{}));
    // again, over the cache that is there
    try Cache.fromArchive(a, io, tmp.dir, tmp.dir, "index.zip");
    try testing.expectEqual(1, (try Cache.read(a, io, tmp.dir)).entries.len);

    var not_index: rstd.zip.Archive = .init(a);
    try not_index.add("a/readme.md", "no packages");
    try tmp.dir.writeFile(io, .{ .sub_path = "other.zip", .data = try not_index.finish() });
    try testing.expectError(error.NotAnIndex, Cache.fromArchive(a, io, tmp.dir, tmp.dir, "other.zip"));
    // the cache that was there stays
    try testing.expectEqual(1, (try Cache.read(a, io, tmp.dir)).entries.len);

    try testing.expectEqualStrings("https://github.com/chasingdaylight/riptide-pkgs/archive/refs/heads/main.zip", try Cache.archiveUrl(a, Cache.default_address) orelse return error.TestUnexpectedResult);
    try testing.expectEqualStrings("https://github.com/a/b/archive/refs/heads/main.zip", try Cache.archiveUrl(a, "https://github.com/a/b.git/") orelse return error.TestUnexpectedResult);
    try testing.expect(try Cache.archiveUrl(a, "https://example.com/a/b") == null);
    try testing.expect(try Cache.archiveUrl(a, "https://github.com/a") == null);
}
