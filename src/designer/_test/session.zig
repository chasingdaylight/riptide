const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const Tied = @import("tied.zig").Tied;

test "adding, placing, naming and removing controls" {
    var tied: Tied = undefined;
    try tied.init(std.testing.allocator, .zig, &.{});
    defer tied.deinit();
    const session = &tied.session;
    try std.testing.expect(!session.dirty());

    const first = try session.add(.button, 10, 9);
    const second = try session.add(.button, 100, 100);
    try std.testing.expectEqualStrings("button1", session.controls.items[first].name);
    try std.testing.expectEqualStrings("button2", session.controls.items[second].name);
    try std.testing.expectEqual(12, session.controls.items[first].x);
    try std.testing.expectEqual(8, session.controls.items[first].y);
    try std.testing.expectEqualSlices(usize, &.{second}, session.selection.items.items);
    try std.testing.expect(session.dirty());

    try std.testing.expectError(error.DuplicateName, session.rename(second, "button1"));
    try std.testing.expectError(error.BadName, session.rename(second, "two words"));
    try std.testing.expectError(error.BadName, session.rename(second, "9lives"));
    try session.rename(second, "cancel");
    try session.setText(second, "Cancel");
    try session.setHandler(second, .click, "cancel");
    try std.testing.expectError(error.NoSuchEvent, session.setHandler(second, .change, "cancel"));
    try std.testing.expectError(error.BadName, session.setHandler(second, .click, "if"));
    try std.testing.expectEqualStrings("cancel", session.handler(second, .click));
    try std.testing.expectEqualStrings("", session.handler(second, .change));
    try std.testing.expectEqual(null, session.current().problem());

    try session.place(second, .{ .x = 40, .y = 40, .width = 2, .height = 30 });
    try std.testing.expectEqual(8, session.controls.items[second].width);

    try session.removeSelected(.stay);
    try std.testing.expectEqual(1, session.controls.items.len);
    try std.testing.expectEqual(null, session.primary());
    // a name that was given up is free again
    _ = try session.add(.button, 0, 0);
    try std.testing.expectEqualStrings("button2", session.controls.items[1].name);
}

test "what is under the mouse" {
    const form: Form = .{ .controls = &.{
        .{ .kind = .groupbox, .name = "box", .x = 0, .y = 0, .width = 100, .height = 100 },
        .{ .kind = .button, .name = "ok", .x = 20, .y = 20, .width = 40, .height = 20 },
    } };
    var session: Session = try .init(std.testing.allocator, &form);
    defer session.deinit();
    // the control added last is on top
    try std.testing.expectEqual(Session.Hit{ .index = 1, .part = .body }, session.hit(30, 30));
    try std.testing.expectEqual(Session.Hit{ .index = 0, .part = .body }, session.hit(5, 5));
    try std.testing.expectEqual(null, session.hit(200, 200));
    // a handle of the selected control comes before what lies there
    _ = try session.click(0, false);
    try std.testing.expectEqual(Session.Hit{ .index = 0, .part = .se }, session.hit(100, 100));
    try std.testing.expectEqual(Session.Hit{ .index = 0, .part = .e }, session.hit(100, 50));
    // every selected control has handles; the primary's come first where they meet
    _ = try session.click(1, true);
    try std.testing.expectEqual(Session.Hit{ .index = 1, .part = .se }, session.hit(60, 40));
    try std.testing.expectEqual(Session.Hit{ .index = 0, .part = .se }, session.hit(100, 100));
    try std.testing.expectEqual(Session.Hit{ .index = 1, .part = .nw }, session.hit(19, 19));
    _ = try session.click(0, false);
    try std.testing.expectEqual(Session.Hit{ .index = 0, .part = .se }, session.hit(100, 100));
}

test "a new control is named after the form's prefix and never takes an ID again" {
    const form: Form = .{ .prefix = "HELLO_", .controls = &.{
        .{ .id = 4, .kind = .button, .name = "HELLO_OK", .width = 40, .height = 20 },
    } };
    var session: Session = try .init(std.testing.allocator, &form);
    defer session.deinit();
    const added = try session.add(.checkbox, 0, 0);
    try std.testing.expectEqualStrings("HELLO_CHECKBOX1", session.controls.items[added].name);
    try std.testing.expectEqualStrings("checkbox1", session.controls.items[added].text);
    try std.testing.expectEqual(5, session.controls.items[added].id);
    // an addition undone does not give its ID again
    var tied: Tied = undefined;
    try tied.init(std.testing.allocator, .zig, &form);
    defer tied.deinit();
    const t = &tied.session;
    const first = t.controls.items[try t.add(.label, 0, 0)].id;
    try std.testing.expect(try t.undo());
    try std.testing.expectEqual(first + 1, t.controls.items[try t.add(.label, 0, 0)].id);
}

test "the form's minimum size is one step" {
    var tied: Tied = undefined;
    try tied.init(std.testing.allocator, .zig, &.{});
    defer tied.deinit();
    const session = &tied.session;
    try session.setMinSize(200, -5);
    try std.testing.expectEqual(200, session.form.min_width);
    try std.testing.expectEqual(0, session.form.min_height);
    try std.testing.expect(session.dirty());
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(0, session.form.min_width);
    try std.testing.expect(!session.dirty());
}

test "settings a kind has, each one step" {
    const form: Form = .{ .controls = &.{
        .{ .kind = .textbox, .name = "name", .width = 40, .height = 20 },
        .{ .kind = .label, .name = "hint", .width = 40, .height = 20 },
    } };
    var tied: Tied = undefined;
    try tied.init(std.testing.allocator, .zig, &form);
    defer tied.deinit();
    const session = &tied.session;
    try session.setFlag(0, .password, true);
    try session.setFlag(0, .disabled, true);
    try std.testing.expectError(error.NoSuchFlag, session.setFlag(0, .sorted, true));
    try std.testing.expectError(error.NoSuchFlag, session.setFlag(1, .password, true));
    try std.testing.expectError(error.NoAlignment, session.setAlignment(0, .right));
    try session.setAlignment(1, .center);
    try std.testing.expectEqual(null, session.current().problem());
    try std.testing.expect(try session.undo());
    try std.testing.expectEqual(.left, session.controls.items[1].alignment);
    try std.testing.expect(try session.undo());
    try std.testing.expect(!session.controls.items[0].flags.contains(.disabled));
    try std.testing.expect(session.controls.items[0].flags.contains(.password));
}

test "the form's handlers, each one step, and the new events of controls" {
    var form: Form = .{ .controls = &.{
        .{ .kind = .listbox, .name = "items", .width = 40, .height = 20 },
        .{ .kind = .combobox, .name = "choice", .width = 40, .height = 20 },
    } };
    form.handlers.set(.load, "start");
    var tied: Tied = undefined;
    try tied.init(std.testing.allocator, .zig, &form);
    defer tied.deinit();
    const session = &tied.session;
    try std.testing.expectEqualStrings("start", session.formHandler(.load));
    try session.setFormHandler(.resize, "relayout");
    try std.testing.expectError(error.BadName, session.setFormHandler(.load, "while"));
    try session.setHandler(0, .double_click, "open");
    try std.testing.expectError(error.NoSuchEvent, session.setHandler(1, .double_click, "open"));
    try session.setHandler(1, .lost_focus, "check");
    try std.testing.expectEqual(null, session.current().problem());
    try std.testing.expect(try session.undo());
    try std.testing.expect(try session.undo());
    try std.testing.expectEqualStrings("relayout", session.formHandler(.resize));
    try std.testing.expect(try session.undo());
    try std.testing.expectEqualStrings("", session.formHandler(.resize));
    try std.testing.expectEqualStrings("start", session.formHandler(.load));
}

test "a new progress bar or slider shows no text" {
    var session: Session = try .init(std.testing.allocator, &.{});
    defer session.deinit();
    const bar = try session.add(.progressbar, 0, 0);
    const slider = try session.add(.slider, 0, 40);
    const button = try session.add(.button, 0, 80);
    try std.testing.expectEqualStrings("", session.controls.items[bar].text);
    try std.testing.expectEqualStrings("", session.controls.items[slider].text);
    try std.testing.expect(session.controls.items[button].text.len != 0);
    try std.testing.expectEqualStrings("progressbar1", session.controls.items[bar].name);
}

test "a handler's name already used for events of another signature is refused" {
    var form: Form = .{ .controls = &.{
        .{ .kind = .textbox, .name = "name", .width = 40, .height = 20 },
    } };
    form.handlers.set(.load, "start");
    var session: Session = try .init(std.testing.allocator, &form);
    defer session.deinit();
    try std.testing.expectError(error.Mismatch, session.setFormHandler(.closing, "start"));
    try std.testing.expectError(error.Mismatch, session.setHandler(0, .key_down, "start"));
    try session.setHandler(0, .key_down, "keyed");
    try std.testing.expectError(error.Mismatch, session.setHandler(0, .character, "keyed"));
    try session.setHandler(0, .character, "typed");
    try session.setFormHandler(.closing, "mayClose");
    // the one use of a name may change to another signature
    try session.setFormHandler(.load, "");
    try session.setFormHandler(.closing, "start");
    try std.testing.expectEqual(null, session.current().problem());
}
