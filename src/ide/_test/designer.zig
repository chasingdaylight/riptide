//! Tests: a form's file opens in a designer tab, which says where its
//! surface goes; the same form is one tab by any of its files; undo and
//! save act on the form; a file that gives no form says why.

const std = @import("std");
const designer_view = @import("../designer_view.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide designer: a form opens in a designer tab, placed, undone and saved" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/w.form.c", .{tmp.sub_path});
    const header = try a.print(".zig-cache/tmp/{s}/w.form.h", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const panel = f.frame.tree.focused;
    const tab = panel.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(designer_view.name, tab.view);
    try testing.expectEqual(@as(usize, 1), f.frame.placements.items.len);
    const d = f.frame.placements.items[0].design;
    try testing.expect(f.frame.placements.items[0].rect.size().x > 0);
    try testing.expectEqual(tab.id, f.frame.last_design_tab);

    // the header is the same form
    try f.frame.queue.push("open", .{ .string = header });
    try f.step();
    try testing.expectEqual(@as(usize, 1), panel.tabs.items.len);

    _ = try d.session.add(.button, 10, 10);
    try testing.expectEqualStrings("w.form.c *", try designer_view.title(a, tab, &f.frame));
    const seen = d.changes;
    try f.frame.queue.push("undo", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqual(@as(usize, 0), d.session.controls.items.len);
    try testing.expect(d.changes != seen);
    try f.frame.queue.push("redo", .{ .tab = tab.id });
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqualStrings("w.form.c", try designer_view.title(a, tab, &f.frame));
    const written = try tmp.dir.readFileAlloc(io, "w.form.c", a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, written, "button1") != null);
}

test "ide designer: a file that gives no form says why, and is read again when opened" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/bad.form.zig", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.form.zig", .data = "not a form\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    try testing.expectEqual(@as(usize, 0), f.frame.placements.items.len);
    const entry = f.frame.designs.find(path) orelse return error.TestUnexpectedResult;
    try testing.expect(entry.opened == .failed);

    // gone, it is a new form
    try tmp.dir.deleteFile(io, "bad.form.zig");
    try f.frame.queue.push("open", .{ .string = path });
    for (0..2) |_| try f.step();
    try testing.expectEqual(@as(usize, 1), f.frame.placements.items.len);
}
