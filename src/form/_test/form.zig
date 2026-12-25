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
    try std.testing.expectEqual(null, (Form{ .prefix = "F_", .controls = &.{ close, other } }).cClash(.{}));
    close.handlers.set(.click, "F_OK");
    const clash = (Form{ .prefix = "F_", .controls = &.{ other, close } }).cClash(.{}).?;
    try std.testing.expectEqual(1, clash.control);
    try std.testing.expectEqualStrings("F_OK", clash.name);
    try std.testing.expectEqual(.function, clash.with);
    const count: Form.Control = .{ .kind = .button, .name = "F_COUNT", .width = 1, .height = 1 };
    try std.testing.expectEqual(.count, (Form{ .prefix = "F_", .controls = &.{count} }).cClash(.{}).?.with);
}

test "C's names that the form's files or the standard header declare" {
    const names: Form.CNames = .{ .own = &.{ "f_form", "f_controls", "F_FORM_H" }, .standard = &.{ "RiptideForm", "riptide_run" } };
    var ok: Form.Control = .{ .kind = .button, .name = "F_OK", .width = 1, .height = 1 };
    try std.testing.expectEqual(null, (Form{ .prefix = "F_", .controls = &.{ok} }).cClash(names));
    ok.handlers.set(.click, "f_form");
    var clash = (Form{ .prefix = "F_", .controls = &.{ok} }).cClash(names).?;
    try std.testing.expectEqual(.declared, clash.with);
    try std.testing.expectEqual(0, clash.control);
    ok.handlers.set(.click, "");
    ok.name = "riptide_run";
    try std.testing.expectEqual(.standard, (Form{ .prefix = "F_", .controls = &.{ok} }).cClash(names).?.with);
    // the form's own handler, which no row holds
    var form: Form = .{ .prefix = "F_" };
    form.handlers.set(.load, "F_FORM_H");
    clash = form.cClash(names).?;
    try std.testing.expectEqual(null, clash.control);
    try std.testing.expectEqual(.declared, clash.with);
    // a name given to a control or a function, as the designer checks it
    ok.name = "F_OK";
    ok.handlers.set(.click, "done");
    const one: Form = .{ .prefix = "F_", .controls = &.{ok} };
    try std.testing.expectEqual(.function, one.cClashOf(names, "done", .control).?);
    try std.testing.expectEqual(null, one.cClashOf(names, "done", .name));
    try std.testing.expectEqual(.function, one.cClashOf(names, "F_OK", .function).?);
    try std.testing.expectEqual(.count, one.cClashOf(names, "F_COUNT", .control).?);
    try std.testing.expectEqual(.standard, one.cClashOf(names, "RiptideForm", .function).?);
    try std.testing.expectEqual(null, one.cClashOf(names, "F_CANCEL", .control));
}
