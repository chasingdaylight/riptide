const std = @import("std");
const rstd = @import("rstd");

const package = @import("../package.zig");
const fake_files = @import("../../packages/_test/fake_files.zig");
const git_repo = @import("../../project/_test/git_repo.zig");

const testing = std.testing;
const io = testing.io;

/// A context whose downloads are `files`', in no real folder.
fn context(files: *fake_files.Files) package.Context {
    return .{ .gpa = testing.allocator, .local = null, .fetcher = files.fetcher(), .riptide = .{ .major = 0, .minor = 1, .patch = 0 } };
}

test "package check reads a folder and a file, and says what is wrong" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var none: fake_files.Files = .{ .urls = &.{} };
    const ctx = context(&none);
    try tmp.dir.createDirPath(io, "zls");
    try tmp.dir.writeFile(io, .{ .sub_path = "zls/0.17.1.riptide_package", .data = fake_files.zls });
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});

    var out: std.Io.Writer.Allocating = .init(a);
    try testing.expectEqual(0, try package.run(a, io, ctx, &.{ "check", dir }, &out.writer));
    try testing.expect(std.mem.find(u8, out.written(), "/zls/0.17.1.riptide_package: zls 0.17.1, language server\n") != null);
    try testing.expect(std.mem.endsWith(u8, out.written(), "1 manifests read, 0 not\n"));

    try tmp.dir.writeFile(io, .{ .sub_path = "zls/0.17.2.riptide_package", .data = "package: { name: zls }" });
    var again: std.Io.Writer.Allocating = .init(a);
    const file = try a.print("{s}/zls/0.17.2.riptide_package", .{dir});
    try testing.expectEqual(1, try package.run(a, io, ctx, &.{ "check", file }, &again.writer));
    try testing.expect(std.mem.find(u8, again.written(), "0.17.2.riptide_package:1: package has no version\n") != null);

    var usage: std.Io.Writer.Allocating = .init(a);
    try testing.expectEqual(2, try package.run(a, io, ctx, &.{"show"}, &usage.writer));
    try testing.expectEqual(2, try package.run(a, io, ctx, &.{"install"}, &usage.writer));
    var no_local: std.Io.Writer.Allocating = .init(a);
    try testing.expectEqual(1, try package.run(a, io, ctx, &.{"list"}, &no_local.writer));
    try testing.expect(std.mem.find(u8, no_local.written(), "LOCALAPPDATA is not set") != null);
}

test "package fetch, install, list and remove, from a local index" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const local = try a.print("{s}/local", .{base});

    var archive: rstd.zip.Archive = .init(a);
    try archive.add("zls.exe", "not a program");
    const zip = try archive.finish();
    var files: fake_files.Files = .{ .urls = &.{.{ fake_files.zls_url, zip }} };
    const ctx = context(&files);

    var out: std.Io.Writer.Allocating = .init(a);
    try testing.expectEqual(1, try package.run(a, io, ctx, &.{ "install", "zls", "--local", local }, &out.writer));
    try testing.expect(std.mem.find(u8, out.written(), "no index is cached") != null);

    try tmp.dir.createDirPath(io, "repo/packages/zls");
    var repo = try tmp.dir.openDir(io, "repo", .{});
    defer repo.close(io);
    const repo_path = try a.print("{s}/repo", .{base});
    try git_repo.init(io, repo, repo_path, &.{.{ "packages/zls/0.17.1.riptide_package", try fake_files.fakeManifest(a, zip) }});
    const real = try tmp.dir.realPathFileAlloc(io, "repo", a);
    std.mem.replaceScalar(u8, real, '\\', '/');
    const address = try a.print("file:///{s}", .{real});

    out.clearRetainingCapacity();
    try testing.expectEqual(0, try package.run(a, io, ctx, &.{ "fetch", "--index", address, "--local", local }, &out.writer));
    try testing.expectEqualStrings("The package index is up to date\n", out.written());
    out.clearRetainingCapacity();
    try testing.expectEqual(0, try package.run(a, io, ctx, &.{ "list", "--local", local }, &out.writer));
    try testing.expectEqualStrings("No package is installed\n", out.written());
    out.clearRetainingCapacity();
    try testing.expectEqual(1, try package.run(a, io, ctx, &.{ "install", "none", "--local", local }, &out.writer));
    try testing.expect(std.mem.find(u8, out.written(), "the index has no none for") != null);
    out.clearRetainingCapacity();
    try testing.expectEqual(0, try package.run(a, io, ctx, &.{ "install", "zls", "--local", local }, &out.writer));
    try testing.expectEqualStrings("ZLS 0.17.1 installed\n", out.written());
    out.clearRetainingCapacity();
    try testing.expectEqual(0, try package.run(a, io, ctx, &.{ "list", "--local", local }, &out.writer));
    try testing.expectEqualStrings("zls 0.17.1, language server\n", out.written());
    out.clearRetainingCapacity();
    try testing.expectEqual(0, try package.run(a, io, ctx, &.{ "remove", "zls", "--local", local }, &out.writer));
    try testing.expectEqualStrings("zls removed\n", out.written());
}
