//! Tests: the palette lists the recent projects and the project's files
//! after the commands, matched by what is typed, and opens the one chosen;
//! `open_recent_project` lists the recent projects alone.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const palette_items = @import("../palette_items.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

test "ide palette items: files after the commands, matched, opened by Return" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "src");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/widget_maker.zig", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = "" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    for (0..2) |_| try f.step();
    try f.key(.p, m.ctrl | m.shift);
    try testing.expect(f.frame.lister.open);

    // the recent project first, then the files
    const all = try palette_items.of(&f.frame, a);
    try testing.expectEqual(@as(usize, 3), all.len);
    try testing.expectEqualStrings("open_project", all[0].command);
    try testing.expectEqualStrings("notes.txt", all[1].name);
    try testing.expectEqualStrings("widget_maker.zig", all[2].name);
    try testing.expectEqualStrings("src", all[2].detail);

    // what is typed matches no command, and the file
    try f.typeText("widget mak");
    const project = f.frame.projects.current orelse return error.TestUnexpectedResult;
    const file = try project.pathOf(a, "src" ++ std.fs.path.sep_str ++ "widget_maker.zig");
    _ = try f.center(try a.print("###item_open_{s}", .{file}));
    try f.key(.@"return", 0);
    try f.step();
    try testing.expect(!f.frame.lister.open);
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(file, tab.expr);
}

test "ide palette items: open_recent_project lists the recent projects alone, and opens one" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "one");
    try tmp.dir.createDirPath(io, "two");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    f.frame.io = io;
    for ([_][]const u8{ "one", "two" }) |name| {
        try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}/{s}", .{ tmp.sub_path, name }) });
        try f.step();
    }
    try testing.expectEqual(@as(usize, 2), f.frame.projects.recent.items.len);
    try testing.expect(std.mem.endsWith(u8, f.frame.projects.recent.items[0], "two"));

    try f.frame.queue.push("open_recent_project", .{});
    for (0..2) |_| try f.step();
    try testing.expect(f.frame.lister.open);
    try testing.expect(f.center("###row_exit") catch null == null);
    const listed = try palette_items.of(&f.frame, a);
    try testing.expectEqual(@as(usize, 2), listed.len);

    // the arrows choose the second, the older
    try f.key(.down, 0);
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try f.step();
    const current = f.frame.projects.current orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, current.root, "one"));
    try testing.expect(std.mem.endsWith(u8, f.frame.projects.recent.items[0], "one"));
}
