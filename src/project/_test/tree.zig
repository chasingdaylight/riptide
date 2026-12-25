//! Tests: a project's tree with hidden and ignored entries, shown grayed
//! or left out, and filtered by name.

const std = @import("std");
const Tree = @import("../Tree.zig");

const testing = std.testing;

fn names(a: std.mem.Allocator, rows: []const Tree.Row) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (rows) |r| {
        if (out.items.len != 0) try out.append(a, ' ');
        try out.appendSlice(a, r.node.name);
        if (r.node.hidden) try out.append(a, 'H');
        if (r.node.ignored) try out.append(a, 'I');
    }
    return out.items;
}

test "project tree: hidden and ignored entries, and a filter" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "src/gen");
    try tmp.dir.createDirPath(io, "zig-out/bin");
    try tmp.dir.createDirPath(io, ".git");
    try tmp.dir.writeFile(io, .{ .sub_path = ".gitignore", .data = "zig-out/\n*.log\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "build.log", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "main.zig", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "zig-out/bin/app.exe", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/.gitignore", .data = "gen/\n!keep.log\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/keep.log", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/gen/out.zig", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/lib.zig", .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tree = try Tree.init(testing.allocator, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}));
    defer tree.deinit();
    var rows = try tree.rows(a, io, .{});
    try testing.expectEqualStrings("src zig-outI .gitignoreH build.logI main.zig", try names(a, rows));
    // the nearer file decides, and what is under an ignored folder is ignored
    rows[0].node.open = true;
    rows[1].node.open = true;
    rows = try tree.rows(a, io, .{});
    try testing.expectEqualStrings("src genI .gitignoreH keep.log lib.zig zig-outI binI .gitignoreH build.logI main.zig", try names(a, rows));
    rows = try tree.rows(a, io, .{ .show_ignored = false });
    try testing.expectEqualStrings("src keep.log lib.zig main.zig", try names(a, rows));

    // a filter reads every folder but those left out, and shows the way to each match
    rows[0].node.open = false;
    rows = try tree.rows(a, io, .{ .filter = "lib" });
    try testing.expectEqualStrings("src lib.zig", try names(a, rows));
    try testing.expect(rows[0].expanded);
    try testing.expectEqual(@as(usize, 1), rows[1].depth);
    rows = try tree.rows(a, io, .{ .filter = "out" });
    try testing.expectEqualStrings("zig-outI", try names(a, rows));
}
