const std = @import("std");

const Form = @import("../../form/Form.zig");
const History = @import("../History.zig");

const gpa = std.testing.allocator;

const buttons: [3]Form.Control = @splat(.{ .kind = .button, .name = "b", .width = 1, .height = 1 });

fn withButtons(n: usize) Form {
    return .{ .name = "Main", .controls = buttons[0..n] };
}

test "a new history has one state, saved" {
    var history: History = try .init(gpa, &.{ .name = "Main" });
    defer history.deinit(gpa);
    try std.testing.expect(!history.canUndo());
    try std.testing.expect(!history.canRedo());
    try std.testing.expect(!history.dirty());
    try std.testing.expectEqual(null, history.undo());
    try std.testing.expectEqual(null, history.redo());
    try std.testing.expectEqualStrings("Main", history.current().form.name);
}

test "undo and redo walk the states and give the selection of each move" {
    var history: History = try .init(gpa, &.{ .name = "Main" });
    defer history.deinit(gpa);
    try history.record(gpa, &withButtons(1), &.{}, &.{0});
    try history.record(gpa, &withButtons(2), &.{0}, &.{ 0, 1 });
    try std.testing.expect(history.dirty());

    const back = history.undo() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(1, back.form.controls.len);
    // the selection from before the change undone
    try std.testing.expectEqualSlices(usize, &.{0}, back.selection);
    const first = history.undo() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(0, first.form.controls.len);
    try std.testing.expectEqualSlices(usize, &.{}, first.selection);
    try std.testing.expect(!history.dirty());
    try std.testing.expectEqual(null, history.undo());

    const again = history.redo() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(1, again.form.controls.len);
    try std.testing.expectEqualSlices(usize, &.{0}, again.selection);
    const last = history.redo() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(2, last.form.controls.len);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1 }, last.selection);
    try std.testing.expectEqual(null, history.redo());
}

test "the history holds its own copy of the controls and selections" {
    var controls = [_]Form.Control{.{ .kind = .button, .name = "b", .x = 5, .width = 1, .height = 1 }};
    var history: History = try .init(gpa, &.{ .name = "Main", .controls = &controls });
    defer history.deinit(gpa);
    controls[0].x = 50;
    try std.testing.expectEqual(5, history.current().form.controls[0].x);

    var selection = [_]usize{ 0, 1 };
    try history.record(gpa, &withButtons(2), &selection, &selection);
    selection[0] = 9;
    try std.testing.expectEqualSlices(usize, &.{ 0, 1 }, history.current().selection);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1 }, history.current().selection_before);
}

test "a change after an undo drops the states undone" {
    var history: History = try .init(gpa, &.{ .name = "Main" });
    defer history.deinit(gpa);
    try history.record(gpa, &withButtons(1), &.{}, &.{0});
    try history.record(gpa, &withButtons(2), &.{0}, &.{1});
    _ = history.undo();
    try history.record(gpa, &withButtons(3), &.{0}, &.{2});
    try std.testing.expect(!history.canRedo());
    try std.testing.expectEqual(3, history.states.items.len);
    try std.testing.expectEqual(3, history.current().form.controls.len);
}

test "the saved state is clean, and is lost when it is dropped" {
    var history: History = try .init(gpa, &.{ .name = "Main" });
    defer history.deinit(gpa);
    try history.record(gpa, &withButtons(1), &.{}, &.{0});
    try history.record(gpa, &withButtons(2), &.{0}, &.{1});
    history.markSaved();
    try std.testing.expect(!history.dirty());
    _ = history.undo();
    try std.testing.expect(history.dirty());
    _ = history.redo();
    try std.testing.expect(!history.dirty());

    // the saved state undone and replaced: no state is the file's any more
    _ = history.undo();
    try history.record(gpa, &withButtons(3), &.{0}, &.{2});
    try std.testing.expectEqual(null, history.saved);
    _ = history.undo();
    try std.testing.expect(history.dirty());
}
