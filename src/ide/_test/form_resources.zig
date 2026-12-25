//! Tests: saving a form of the open project writes the project's
//! resources.rc, with the icons its forms name (#21)

const std = @import("std");
const designer_view = @import("../designer_view.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide form resources: saving a form with an icon writes the project's script" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.createDirPath(io, "ui");

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = root });
    for (0..2) |_| try f.step();
    try f.frame.queue.push("new_form", .{});
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(designer_view.name, tab.view);
    try f.frame.queue.push("new_form", .{ .tab = tab.id, .string = try a.print("{s}/ui/main.form.zig", .{root}) });
    for (0..2) |_| try f.step();
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;

    // no icon, no script
    _ = try d.session.add(.button, 10, 10);
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "resources.rc", .{}));

    try d.session.setIcon("../app.ico");
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    const script = try tmp.dir.readFileAlloc(io, "resources.rc", a, .limited(1 << 16));
    try testing.expect(std.mem.endsWith(u8, script, "RIPTIDE____APP_ICO ICON \"app.ico\"\n"));
}
