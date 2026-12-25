const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const Tied = @import("tied.zig").Tied;

const gpa = std.testing.allocator;

const two_buttons: Form = .{ .title = "Main", .controls = &.{
    .{ .kind = .button, .name = "ok", .text = "OK", .x = 8, .y = 8, .width = 80, .height = 24 },
    .{ .kind = .button, .name = "cancel", .text = "Cancel", .x = 96, .y = 8, .width = 80, .height = 24 },
} };

fn expectUndoRedo(session: *Session) !void {
    try std.testing.expect(session.canUndo());
    try std.testing.expect(try session.undo());
    try std.testing.expect(!session.dirty());
    try std.testing.expect(try session.redo());
    try std.testing.expect(session.dirty());
}

test "every kind of change is undone and redone" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &two_buttons);
    defer tied.deinit();
    const session = &tied.session;
    try std.testing.expect(!session.canUndo());
    try std.testing.expect(!try session.undo());

    _ = try session.add(.label, 0, 40);
    try expectUndoRedo(session);
    try std.testing.expectEqual(3, session.controls.items.len);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(2, session.controls.items.len);

    _ = try session.click(0, false);
    try session.removeSelected(.stay);
    try expectUndoRedo(session);
    try std.testing.expectEqualStrings("cancel", session.controls.items[0].name);
    try std.testing.expect(try session.undo());

    try session.place(1, .{ .x = 100, .y = 100, .width = 50, .height = 20 });
    try expectUndoRedo(session);
    try std.testing.expectEqual(100, session.controls.items[1].x);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(96, session.controls.items[1].x);

    try session.rename(0, "accept");
    try expectUndoRedo(session);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqualStrings("ok", session.controls.items[0].name);

    try session.setText(1, "Stop");
    try expectUndoRedo(session);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqualStrings("Cancel", session.controls.items[1].text);

    try session.setText(null, "A title");
    try expectUndoRedo(session);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqualStrings("Main", session.form.title);

    try session.setHandler(0, .click, "accept");
    try expectUndoRedo(session);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqualStrings("", session.handler(0, .click));

    try session.resizeForm(200, 100);
    try expectUndoRedo(session);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(480, session.form.width);

    try std.testing.expectEqual(null, session.current().problem());
}

test "a change that changes nothing is no step" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &two_buttons);
    defer tied.deinit();
    const session = &tied.session;
    try session.rename(0, "ok");
    try session.setText(0, "OK");
    try session.place(0, .{ .x = 8, .y = 8, .width = 80, .height = 24 });
    try session.resizeForm(480, 320);
    try session.setHandler(0, .click, "");
    try std.testing.expect(!session.canUndo());
    try std.testing.expect(!session.dirty());
}

test "a step that is open makes its changes one" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &two_buttons);
    defer tied.deinit();
    const session = &tied.session;
    // a drag: one change per move of the mouse
    _ = try session.click(1, false);
    try session.begin();
    var x: i32 = 100;
    while (x <= 140) : (x += 4) try session.place(1, .{ .x = x, .y = 8, .width = 80, .height = 24 });
    // no undo in the middle of a step
    try std.testing.expect(!session.canUndo());
    try std.testing.expect(!try session.undo());
    // steps nest; the inner one records nothing of its own
    try session.begin();
    try session.setText(1, "Stop");
    try session.end();
    try std.testing.expect(!session.canUndo());
    try session.end();

    try std.testing.expectEqual(140, session.controls.items[1].x);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(96, session.controls.items[1].x);
    try std.testing.expectEqualStrings("Cancel", session.controls.items[1].text);
    try std.testing.expect(!session.canUndo());

    // a step in which nothing changed: a click without a move
    try session.begin();
    try session.end();
    try std.testing.expect(!session.canUndo());
    try std.testing.expect(session.canRedo());
}

test "undo and redo select what the change was about" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &two_buttons);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.click(0, false);
    try session.removeSelected(.stay);
    try std.testing.expectEqual(null, session.primary());
    // the removed control comes back selected
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(0, session.primary());
    try std.testing.expect(try session.redo());
    try std.testing.expectEqual(null, session.primary());

    // an added control is selected again when its addition is redone
    _ = try session.click(0, false);
    const added = try session.add(.button, 0, 60);
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(0, session.primary());
    try std.testing.expect(try session.redo());
    try std.testing.expectEqual(added, session.primary());
}

test "a new change after an undo starts a branch, with nothing to redo" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &two_buttons);
    defer tied.deinit();
    const session = &tied.session;
    _ = try session.add(.label, 0, 40);
    _ = try session.add(.label, 0, 80);
    try std.testing.expect(try session.undo());
    try session.setText(0, "Yes");
    try std.testing.expect(!session.canRedo());
    try std.testing.expect(!try session.redo());
    try std.testing.expectEqual(3, session.controls.items.len);
}

test "undoing back to the saved form leaves it clean" {
    var tied: Tied = undefined;
    try tied.init(gpa, .zig, &two_buttons);
    defer tied.deinit();
    const session = &tied.session;
    try session.setText(0, "Yes");
    tied.markSaved();
    try std.testing.expect(!session.dirty());
    try session.setText(0, "No");
    try std.testing.expect(session.dirty());
    try std.testing.expect(try session.undo());
    try std.testing.expect(!session.dirty());
    try std.testing.expect(try session.undo());
    try std.testing.expect(session.dirty());
    try std.testing.expect(try session.redo());
    try std.testing.expect(!session.dirty());
}
