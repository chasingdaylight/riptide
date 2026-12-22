//! Tests: the history of places gone to, and going back and forward in it.

const std = @import("std");
const availability = @import("../availability.zig");
const frame_test = @import("frame.zig");
const history = @import("../history.zig");
const Availability = @import("../../ui/commands/Availability.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "history: recording drops what was ahead, and keeps the last 64" {
    var h: history.History = .init(testing.allocator);
    defer h.deinit();
    try testing.expect(!h.canGoBack() and !h.canGoForward());
    try h.record(.{ .path = "a", .line = 1, .column = 1 }, .{ .path = "b", .line = 2, .column = 1 });
    try h.record(null, .{ .path = "c", .line = 3, .column = 1 });
    try testing.expectEqual(@as(usize, 3), h.places.items.len);
    h.index = 0;
    try testing.expect(h.canGoForward());
    try h.record(.{ .path = "a", .line = 5, .column = 2 }, .{ .path = "d", .line = 1, .column = 1 });
    try testing.expectEqual(@as(usize, 2), h.places.items.len);
    try testing.expectEqual(@as(u32, 5), h.places.items[0].line);
    try testing.expectEqualStrings("d", h.places.items[1].path);
    for (0..100) |i| try h.record(null, .{ .path = "e", .line = @intCast(i + 10), .column = 1 });
    try testing.expectEqual(history.max_places, h.places.items.len);
    try testing.expectEqual(history.max_places - 1, h.index);
}

fn cursorRow(f: *Fixture) !u64 {
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const d = f.frame.documents.find(t.expr) orelse return error.TestUnexpectedResult;
    return d.buf.pointOf(d.buf.primarySelection().cursor).row;
}

test "ide history: go_back and go_forward return to the places gone to" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "1\n2\n3\n4\n5\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.txt", .data = "one\ntwo\nthree\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const enabled = struct {
        fn of(x: *Fixture, name: []const u8) bool {
            return Availability.of(availability.of(&x.frame), name).enabled;
        }
    }.of;
    try testing.expect(!enabled(&f, "go_back") and !enabled(&f, "go_forward"));
    for ([_][]const u8{ "a.txt:4", "b.txt:2" }) |at| {
        try f.frame.queue.push("find_code_location", .{ .string = try a.print("{s}/{s}", .{ root, at }) });
        for (0..3) |_| try f.step();
    }
    try testing.expectEqual(@as(u64, 1), try cursorRow(&f));
    try testing.expect(enabled(&f, "go_back") and !enabled(&f, "go_forward"));

    try f.frame.queue.push("go_back", .{});
    for (0..3) |_| try f.step();
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, t.expr, "a.txt"));
    try testing.expectEqual(@as(u64, 3), try cursorRow(&f));
    try testing.expect(enabled(&f, "go_forward"));

    try f.frame.queue.push("go_forward", .{});
    for (0..3) |_| try f.step();
    try testing.expectEqual(@as(u64, 1), try cursorRow(&f));
    try f.frame.queue.push("go_forward", .{});
    try f.step();
    try testing.expectEqualStrings("Nothing to go forward to", f.frame.status);
}
