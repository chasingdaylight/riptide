const std = @import("std");

const Form = @import("../Form.zig");

test "what keeps a form from being written" {
    const button: Form.Control = .{ .kind = .button, .name = "ok", .width = 1, .height = 1 };
    try std.testing.expectEqual(null, (Form{ .controls = &.{button} }).problem());
    try std.testing.expect((Form{ .controls = &.{ button, button } }).problem().? == .duplicate_name);
    var bad = button;
    bad.name = "while";
    try std.testing.expect((Form{ .controls = &.{bad} }).problem().? == .bad_name);
    bad.name = "2nd";
    try std.testing.expect((Form{ .controls = &.{bad} }).problem().? == .bad_name);
    bad = button;
    bad.handlers.set(.change, "edited");
    try std.testing.expect((Form{ .controls = &.{bad} }).problem().? == .no_such_event);
    bad = button;
    bad.handlers.set(.click, "not a name");
    try std.testing.expect((Form{ .controls = &.{bad} }).problem().? == .bad_name);
    bad = button;
    bad.text = "\xff";
    try std.testing.expect((Form{ .controls = &.{bad} }).problem().? == .bad_text);
    try std.testing.expect((Form{ .title = "\xff" }).problem().? == .bad_text);
}

test "forms that say the same" {
    var a: Form.Control = .{ .id = 1, .kind = .button, .name = "ok", .width = 1, .height = 1 };
    var b = a;
    b.id = 7;
    b.name = try std.testing.allocator.dupe(u8, "ok");
    defer std.testing.allocator.free(b.name);
    try std.testing.expect(Form.same(&.{ .controls = &.{a} }, &.{ .controls = &.{b} }));
    a.handlers.set(.click, "done");
    try std.testing.expect(!Form.same(&.{ .controls = &.{a} }, &.{ .controls = &.{b} }));
    try std.testing.expect(!Form.same(&.{ .title = "A" }, &.{ .title = "B" }));
}

test "C's names that are two things" {
    var close: Form.Control = .{ .kind = .button, .name = "F_CLOSE", .width = 1, .height = 1 };
    const other: Form.Control = .{ .kind = .button, .name = "F_OK", .width = 1, .height = 1 };
    try std.testing.expectEqual(null, (Form{ .prefix = "F_", .controls = &.{ close, other } }).cClash());
    close.handlers.set(.click, "F_OK");
    const clash = (Form{ .prefix = "F_", .controls = &.{ other, close } }).cClash().?;
    try std.testing.expectEqual(1, clash.control);
    try std.testing.expectEqualStrings("F_OK", clash.name);
    try std.testing.expectEqual(.function, clash.with);
    const count: Form.Control = .{ .kind = .button, .name = "F_COUNT", .width = 1, .height = 1 };
    try std.testing.expectEqual(.count, (Form{ .prefix = "F_", .controls = &.{count} }).cClash().?.with);
}
