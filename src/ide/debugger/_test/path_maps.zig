//! Tests: the File Path Maps view's rows, the user's maps before the
//! project's, added, named in place and taken out, each in its own file
//! (#731).

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const project = @import("../../../project/__root__.zig");
const Evaluator = @import("../Evaluator.zig");
const UserPathMaps = @import("../UserPathMaps.zig");
const views = @import("../watch/views.zig");
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide path maps: the rows of the File Path Maps view" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var ev: Evaluator = .init(testing.allocator);
    defer ev.deinit();
    const c = try ev.scope(1, .{ .entries = .{
        .breakpoints = &.{.{ .file = "a.c", .line = 1, .column = 1, .bound = .no, .elsewhere = .{ .files = &.{"D:/ci/a.c"} } }},
        .user_path_maps = &.{ .{ .source = "D:/ci", .dest = "C:/me" }, .{} },
        .project_path_maps = &.{.{ .source = "/src", .dest = "C:/src" }},
    } });
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    const rows = try watch_rows.of(c, arena.allocator(), &view, &ev.rules, "query:file_path_maps");
    const want = [_][]const u8{ "Add File Path Map", "D:/ci  \u{2192}  C:/me", "(source path)  \u{2192}  (destination path)", "/src  \u{2192}  C:/src  (Project)" };
    try testing.expectEqual(want.len, rows.len);
    for (want, rows) |w, r| try testing.expectEqualStrings(w, r.expr);
    // a breakpoint without code, whose file is built from elsewhere, says so
    const bps = try watch_rows.of(c, arena.allocator(), &view, &ev.rules, "query:breakpoints");
    try testing.expectEqualStrings("a.c:1:1  (No code; its file may be one in another folder)", bps[bps.len - 1].expr);
}

test "ide path maps: the user's maps as config text, one empty among them" {
    var maps: UserPathMaps = .init(testing.allocator);
    defer maps.deinit();
    try maps.add(.{ .source = "D:/ci", .dest = "C:\\me" });
    try maps.add(.{});
    // the folder it has already
    try maps.put(.{ .source = "d:\\CI\\", .dest = "C:/you" });
    const text = try maps.write(testing.allocator);
    defer testing.allocator.free(text);
    var again: UserPathMaps = .init(testing.allocator);
    defer again.deinit();
    try testing.expect(!try again.read(text));
    try testing.expect(try again.read(text));
    try testing.expectEqual(2, again.list.items.len);
    try testing.expectEqualStrings("D:/ci", again.list.items[0].source);
    try testing.expectEqualStrings("C:/you", again.list.items[0].dest);
    try testing.expectEqualStrings("", again.list.items[1].source);
}

test "ide path maps: added, named in place and taken out, each in its own file" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = project.Settings.file_name, .data = "file_path_map: { source: \"D:/lib\", dest: \"C:/lib\" }\n" });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.user_path = try a.print("{s}/test.riptide_user", .{root});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const p = try f.frame.projects.get(io);
    try f.frame.queue.push(views.file_path_maps_name, .{ .panel = f.frame.tree.focused.id });
    for (0..2) |_| try f.step();

    // the first row adds one, in the user's file; opened, its two folders
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try f.step();
    const users = &f.frame.user_path_maps.list;
    try testing.expectEqual(1, users.items.len);
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    for ([_][]const u8{ "D:/ci", "C:/me" }) |text| {
        try f.key(.down, 0);
        try f.key(.right, 0);
        try f.typeText(text);
        try f.key(.@"return", 0);
        try f.step();
    }
    try testing.expectEqualStrings("D:/ci", users.items[0].source);
    try testing.expectEqualStrings("C:/me", users.items[0].dest);
    const text = try tmp.dir.readFileAlloc(io, "test.riptide_user", a, .limited(1 << 20));
    try testing.expect(std.mem.find(u8, text, "D:/ci") != null and std.mem.find(u8, text, "D:/lib") == null);
    try testing.expect(harness.findString(f.h.state.rootBox() orelse return error.TestUnexpectedResult, "D:/ci  \u{2192}  C:/me") != null);

    // the project's, after it, taken out of the project's file
    try f.key(.down, 0);
    try f.key(.delete, 0);
    try f.step();
    try testing.expectEqual(0, p.settings.debugging.path_maps.items.len);
    try testing.expectEqual(1, users.items.len);

    // the file changed outside: read again, and no other map changed by its number
    try tmp.dir.writeFile(io, .{ .sub_path = "test.riptide_user", .data = "file_path_map: { source: \"E:/x\", dest: \"C:/x\" }\n" });
    for (0..3) |_| try f.key(.up, 0);
    try f.key(.delete, 0);
    try f.step();
    try testing.expectEqual(1, users.items.len);
    try testing.expectEqualStrings("E:/x", users.items[0].source);
    try f.key(.delete, 0);
    try f.step();
    try testing.expectEqual(0, users.items.len);
}
