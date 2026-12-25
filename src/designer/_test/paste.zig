const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;
const gpa = testing.allocator;

const hello: Form = .{ .controls = &.{
    .{ .id = 0, .kind = .label, .name = "prompt", .text = "Name:", .x = 16, .y = 20, .width = 80, .height = 20 },
    .{ .id = 1, .kind = .button, .name = "close", .text = "Close", .x = 236, .y = 110, .width = 88, .height = 26, .handlers = .initDefault("", .{ .click = "close" }) },
} };

test "the selected controls are copied in their order on the form" {
    var session: Session = try .init(gpa, &hello);
    defer session.deinit();
    _ = try session.click(1, false);
    _ = try session.click(0, true);
    const picked = try session.selected(gpa, .with);
    defer gpa.free(picked);
    try testing.expectEqual(2, picked.len);
    try testing.expectEqualStrings("prompt", picked[0].name);
    try testing.expectEqualStrings("close", picked[1].name);
}

test "pasted controls keep free names, get new ones else, and move clear of the others" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &hello);
    defer tied.deinit();
    const session = &tied.session;
    const from_elsewhere = [_]Form.Control{
        .{ .id = 9, .kind = .button, .name = "close", .text = "Quit", .x = 236, .y = 110, .width = 88, .height = 26 },
        .{ .id = 4, .kind = .checkbox, .name = "loud", .text = "Loud", .x = 40, .y = 60, .width = 120, .height = 20 },
    };
    try session.paste(&from_elsewhere);
    try testing.expectEqual(4, session.controls.items.len);
    const quit = session.controls.items[2];
    const loud = session.controls.items[3];
    try testing.expectEqualStrings("button1", quit.name);
    try testing.expectEqualStrings("Quit", quit.text);
    try testing.expectEqualStrings("loud", loud.name);
    // Quit lay on Close: both move together, by two steps of the grid
    try testing.expectEqual(244, quit.x);
    try testing.expectEqual(118, quit.y);
    try testing.expectEqual(48, loud.x);
    // new IDs, never one of the form's
    try testing.expectEqual(2, quit.id);
    try testing.expectEqual(3, loud.id);
    // the pasted controls are selected, the last the primary
    try testing.expectEqualSlices(usize, &.{ 2, 3 }, session.selection.items.items);
    try testing.expectEqual(null, session.current().problem());
    // one step
    try testing.expect(try session.undo());
    try testing.expectEqual(2, session.controls.items.len);
}

test "a form with a prefix names pasted controls after it" {
    var session: Session = try .init(gpa, &.{ .prefix = "HELLO_", .controls = &.{
        .{ .id = 0, .kind = .button, .name = "HELLO_OK", .width = 40, .height = 20 },
    } });
    defer session.deinit();
    try session.paste(&.{.{ .kind = .button, .name = "HELLO_OK", .x = 100, .width = 40, .height = 20 }});
    try testing.expectEqualStrings("HELLO_BUTTON1", session.controls.items[1].name);
    // nothing lay in the way
    try testing.expectEqual(100, session.controls.items[1].x);
    // a name without the prefix, from a Zig form, is not kept either; one with it is
    try session.paste(&.{
        .{ .kind = .label, .name = "prompt", .x = 200, .width = 40, .height = 20 },
        .{ .kind = .label, .name = "HELLO_PROMPT", .x = 300, .width = 40, .height = 20 },
    });
    try testing.expectEqualStrings("HELLO_LABEL1", session.controls.items[2].name);
    try testing.expectEqualStrings("HELLO_PROMPT", session.controls.items[3].name);
}

test "duplicating copies the selection beside it, with its handlers, as one step" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &hello);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(1, false);
    try session.duplicateSelected();
    try testing.expectEqual(3, session.controls.items.len);
    const copy = session.controls.items[2];
    try testing.expectEqualStrings("button1", copy.name);
    try testing.expectEqualStrings("close", copy.handlers.get(.click));
    try testing.expectEqual(244, copy.x);
    try session.duplicateSelected();
    // the copy of the copy moves clear of both
    try testing.expectEqual(252, session.controls.items[3].x);
    try testing.expect(try session.undo());
    try testing.expect(try session.undo());
    try testing.expectEqual(2, session.controls.items.len);
    try testing.expectEqualSlices(usize, &.{1}, session.selection.items.items);
}

test "a form read and a control pasted keep their own copies of an image's path" {
    var path = "old.bmp".*;
    const picture: Form.Control = .{ .kind = .picture, .name = "logo", .image = &path, .width = 40, .height = 40 };
    var session: Session = try .init(gpa, &.{ .controls = &.{picture} });
    defer session.deinit();
    try session.paste(&.{picture});
    @memset(&path, 0);
    for (session.controls.items) |*c| try testing.expectEqualStrings("old.bmp", c.image);
}

test "pasting nothing changes nothing" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &hello);
    defer tied.deinit();
    const session = &tied.session;
    try session.paste(&.{});
    try session.duplicateSelected();
    try testing.expect(!session.dirty());
}
