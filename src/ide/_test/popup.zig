//! Tests: the designer's question of a tab control put over controls is
//! asked inside the window, over everything, and its answer goes to the
//! form: Yes by its button, No by Escape (#392); a key pressed before it
//! was drawn, or just after, does not answer it (#515)

const std = @import("std");
const frame_test = @import("frame.zig");
const popup = @import("../popup.zig");
const PopupKeys = @import("../PopupKeys.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide popup: a tab control over a button asks inside the window" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/p.form.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 800, .y = 600 };
    f.frame.io = testing.io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const d = f.frame.placements.items[0].design;
    _ = try d.session.add(.button, 20, 20);
    _ = try d.session.add(.tabs, 10, 10);
    const before = d.session.recorded().controls;
    try d.session.setPages(1, &.{"General"});
    try d.askPages(before);
    try testing.expectEqual(d, popup.asking(&f.frame));

    // asked, over the window: the form's surface is hidden meanwhile
    try f.step();
    try f.step();
    try testing.expect(f.frame.panel_frame.query_open);
    try f.click(.left, "Yes###popup_yes");
    try testing.expectEqual(null, d.pages_asked);
    try testing.expectEqual(null, popup.asking(&f.frame));
    try testing.expectEqual(1, d.session.controls.items[0].page);

    // asked again after an undo, and Escape is No
    try testing.expect(try d.session.undo());
    try d.session.selection.only(testing.allocator, 1);
    try d.session.moveSelected(300, 0);
    const again = d.session.recorded().controls;
    try d.session.moveSelected(-300, 0);
    try d.askPages(again);
    try testing.expect(d.pages_asked != null);
    try f.step();
    try f.popupKey(.esc);
    try testing.expectEqual(null, d.pages_asked);
    try testing.expectEqual(0, d.session.controls.items[0].page);
    try f.step();
    try testing.expect(!f.frame.panel_frame.query_open);
}

test "ide popup: a key pressed before the question or just after it does not answer" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/p.form.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 800, .y = 600 };
    f.frame.io = testing.io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const d = f.frame.placements.items[0].design;
    _ = try d.session.add(.button, 20, 20);
    _ = try d.session.add(.tabs, 10, 10);
    const before = d.session.recorded().controls;
    try d.session.setPages(1, &.{"General"});

    // Return pressed in the frame that first asks
    try d.askPages(before);
    try f.key(.@"return", 0);
    try testing.expect(d.pages_asked != null);

    // past the delay, a repeat of a key held down still does not answer
    f.h.now_us += PopupKeys.delay_us;
    try f.h.push(.{ .kind = .press, .key = .@"return", .is_repeat = true });
    try f.step();
    try f.step();
    try testing.expect(d.pages_asked != null);

    // a key pressed past the delay does
    try f.key(.@"return", 0);
    try testing.expectEqual(null, d.pages_asked);
    try testing.expectEqual(1, d.session.controls.items[0].page);
}
