//! Tests: a server's life and diagnostics, against the fake server that
//! `zig build test` builds.

const std = @import("std");
const build_options = @import("build_options");
const Server = @import("../Server.zig");
const Problem = @import("../../project/problems.zig").Problem;

const testing = std.testing;
const Io = std.Io;

/// Polls `server` until `done` holds, for five seconds at most.
pub fn waitFor(server: *Server, ctx: anytype, comptime done: fn (@TypeOf(ctx), *Server) bool) !void {
    for (0..500) |_| {
        _ = try server.poll();
        if (done(ctx, server)) return;
        try server.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn running(_: void, s: *Server) bool {
    return s.state == .running;
}

/// Whether the diagnostics of `want.path` are `want.count` in number.
const Want = struct { path: []const u8, count: usize };

fn counted(want: Want, s: *Server) bool {
    for (s.diagnostics.items) |f| if (std.mem.eql(u8, f.path, want.path)) return f.list.len == want.count;
    return want.count == 0;
}

test "lsp server: life, changes and diagnostics" {
    const gpa = testing.allocator;
    const io = testing.io;
    const root = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(root);
    const path = try Io.Dir.path.join(gpa, &.{ root, "a b.zig" });
    defer gpa.free(path);

    const server = try Server.start(gpa, io, &.{build_options.fake_lsp_exe}, root, "zig", .{});
    defer server.finish();
    try waitFor(server, {}, running);
    try testing.expectEqual(.incremental, server.sync_kind);

    try testing.expect(server.wants(path, 1));
    try server.update(path, 1, "fine\nbad here\n");
    try testing.expect(!server.wants(path, 1));
    try waitFor(server, Want{ .path = path, .count = 1 }, counted);
    const first = server.diagnostics.items[0].list[0];
    try testing.expectEqualStrings("bad on line 2", first.message);
    try testing.expectEqual(1, first.range.start.line);

    // edits the server applies to its copy: what it reports shows they were right
    try server.update(path, 2, "fine\nbad here\nodd \u{1F600} bad\n");
    try waitFor(server, Want{ .path = path, .count = 3 }, counted);
    try server.update(path, 3, "fine\nodd \u{1F600} bad\n");
    try waitFor(server, Want{ .path = path, .count = 2 }, counted);
    for (server.diagnostics.items[0].list) |d| {
        try testing.expectEqual(1, d.range.start.line);
        // after the emoji, which is two UTF-16 units
        if (d.severity == .@"error") try testing.expectEqual(7, d.range.start.character);
    }

    // as problems: 1-based, the column in bytes
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var problems: std.ArrayList(Problem) = .empty;
    try server.appendProblems(arena.allocator(), &problems);
    try testing.expectEqual(2, problems.items.len);
    for (problems.items) |p| {
        try testing.expectEqualStrings(path, p.path);
        try testing.expectEqual(2, p.line);
        switch (p.severity) {
            .@"error" => try testing.expectEqual(10, p.column),
            .warning => try testing.expectEqual(1, p.column),
            .note => return error.TestUnexpectedNote,
        }
    }

    // the same text at a new version sends nothing
    const version = server.diagnostics_version;
    try server.update(path, 4, "fine\nodd \u{1F600} bad\n");
    for (0..10) |_| {
        _ = try server.poll();
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try testing.expectEqual(version, server.diagnostics_version);

    try server.close(path);
    try testing.expectEqual(0, server.opened().len);
    try testing.expectEqual(0, server.diagnostics.items.len);

    // its log and its answer to the configuration it asked for
    try testing.expect(std.mem.find(u8, server.log.items, "fake server started") != null);
    try testing.expect(server.broken == null);

    // `shutdown`, then `exit` at its answer, which the server ends at
    try server.shutdown();
    try waitFor(server, {}, ended);
    const end = server.end orelse return error.TestExpectedEnd;
    try testing.expectEqual(Server.End{ .exited = 0 }, end);
}

fn ended(_: void, s: *Server) bool {
    return s.state == .ended;
}

test "lsp server: a server that cannot start" {
    const gpa = testing.allocator;
    const io = testing.io;
    const root = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(root);
    const server = try Server.start(gpa, io, &.{"riptide-no-such-server"}, root, "zig", .{});
    defer server.finish();
    try waitFor(server, {}, ended);
    const end = server.end orelse return error.TestExpectedEnd;
    try testing.expect(end == .failed);
    // nothing is sent to a server that is not there
    try server.update("x", 1, "text");
    try testing.expectEqual(0, server.opened().len);
}
