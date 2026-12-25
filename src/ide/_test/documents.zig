//! Tests: large files read on threads of their own, which become documents
//! when read, are waited for by `open` and when the documents go, and
//! whose failures are kept until forgotten.

const std = @import("std");
const documents = @import("../documents.zig");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");

const testing = std.testing;
const Documents = documents.Documents;

/// A file of `lines` numbered lines in `tmp`, and its path from the
/// working folder.
fn sample(a: std.mem.Allocator, tmp: testing.TmpDir, lines: usize) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    for (0..lines) |i| try out.writer.print("line {d}\n", .{i});
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "big.txt", .data = out.written() });
    return a.print(".zig-cache/tmp/{s}/big.txt", .{tmp.sub_path});
}

/// Waits for the reads running to end.
fn waitLoads(docs: *const Documents) void {
    for (docs.loads.items) |l| while (!l.finished()) std.Thread.yield() catch {};
}

test "ide documents: a large file is read on a thread, then is a document" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try sample(arena.allocator(), tmp, 5000);
    var docs: Documents = .init(testing.allocator);
    defer docs.deinit();
    docs.async_min_bytes = 1024;
    try testing.expect(try docs.request(testing.io, path) == null);
    try testing.expect(docs.isLoading(path));
    try testing.expect(docs.find(path) == null);
    // asked for again while it is read, it is not read twice
    try testing.expect(try docs.request(testing.io, path) == null);
    try testing.expectEqual(@as(usize, 1), docs.loads.items.len);
    waitLoads(&docs);
    try docs.poll(null);
    try testing.expect(!docs.isLoading(path));
    const d = docs.find(path) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 5001), d.buf.lineCount());
    try testing.expectEqual(d, (try docs.request(testing.io, path)) orelse return error.TestUnexpectedResult);
}

test "ide documents: a small file is read at once; open waits for a read on a thread" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try sample(arena.allocator(), tmp, 100);
    var docs: Documents = .init(testing.allocator);
    defer docs.deinit();
    try testing.expect(try docs.request(testing.io, path) != null);
    docs.forgetSaved(path);
    docs.async_min_bytes = 16;
    try testing.expect(try docs.request(testing.io, path) == null);
    const d = try docs.open(testing.io, path);
    try testing.expectEqual(@as(usize, 1), docs.list.items.len);
    try testing.expectEqual(@as(usize, 0), docs.loads.items.len);
    try testing.expectEqual(@as(u64, 101), d.buf.lineCount());
}

test "ide documents: a read still running when they go is waited for" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try sample(arena.allocator(), tmp, 20000);
    var docs: Documents = .init(testing.allocator);
    docs.async_min_bytes = 16;
    try testing.expect(try docs.request(testing.io, path) == null);
    // the testing allocator finds a leak if the buffer read is not freed
    docs.deinit();
}

test "ide documents: a failed read on a thread is kept until forgotten" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "folder", .default_dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/folder", .{tmp.sub_path});
    var docs: Documents = .init(testing.allocator);
    defer docs.deinit();
    // a folder is read on a thread when every file is
    docs.async_min_bytes = 0;
    try testing.expect(try docs.request(testing.io, path) == null);
    waitLoads(&docs);
    try docs.poll(null);
    try testing.expectError(error.CannotRead, docs.request(testing.io, path));
    try testing.expectEqual(@as(usize, 0), docs.loads.items.len);
    docs.forgetSaved(path);
    try testing.expectEqual(@as(usize, 0), docs.failed.items.len);
    try testing.expect(try docs.request(testing.io, path) == null);
}

test "ide documents: a text tab says its large file is being read, then shows it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try sample(arena.allocator(), tmp, 5000);
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    f.frame.documents.async_min_bytes = 1024;
    try f.frame.queue.push("open", .{ .string = path });
    try f.step();
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const reading = try arena.allocator().print("Reading \"{s}\".", .{path});
    try testing.expect(harness.findString(root, reading) != null);
    try testing.expect(f.frame.documents.isLoading(path));
    waitLoads(&f.frame.documents);
    for (0..2) |_| try f.step();
    const d = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 5001), d.buf.lineCount());
}
