//! Tests: the properties refuse, in a C form, a name that its files or the
//! standard header declare, or that a control and a function would share

const std = @import("std");

const text = @import("rstd").text;

const Design = @import("../Design.zig");
const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const files = @import("../../code/files.zig");
const properties = @import("../properties.zig");

const testing = std.testing;

const form: Form = .{
    .prefix = "F_",
    .controls = &.{
        .{ .kind = .button, .name = "F_OK", .width = 80, .height = 26 },
        .{ .kind = .button, .name = "F_CANCEL", .width = 80, .height = 26 },
    },
};

test "c names: the properties refuse what C would not take" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var session: Session = try .init(testing.allocator, &form);
    defer session.deinit();
    session.c_names = .{ .own = &.{ "f_form", "F_FORM_H" }, .standard = &.{"riptide_run"} };
    _ = try session.click(0, false);

    try testing.expectEqualStrings("\"F_FORM_H\" is a name the form's files declare in C.", (try properties.set(a, &session, .name, "F_FORM_H")) orelse "");
    try testing.expectEqualStrings("\"riptide_run\" is a name of the standard file riptide_form.h.", (try properties.set(a, &session, .click, "riptide_run")) orelse "");
    try testing.expectEqualStrings("\"F_CANCEL\" names both a control and a function, which C does not tell apart.", (try properties.set(a, &session, .click, "F_CANCEL")) orelse "");
    try testing.expectEqualStrings("\"F_COUNT\" is the name of the form's count in C.", (try properties.set(a, &session, .name, "F_COUNT")) orelse "");
    try testing.expectEqual(null, try properties.set(a, &session, .click, "f_ok_click"));
    try testing.expectError(error.Clash, session.rename(1, "f_ok_click"));
    try testing.expectError(error.Clash, session.setFormHandler(.load, "F_OK"));
    try testing.expectEqualStrings("F_OK", session.controls.items[0].name);

    // a Zig form has no such names
    session.c_names = null;
    try testing.expectEqual(null, try properties.set(a, &session, .name, "F_FORM_H"));
}

test "c names: a C design knows its names before and after a change" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const where = try files.paths(a, "w.form.c");
    const fresh = try files.new(a, &where);
    var buffers: [2]text.Buffer = .{ try .initText(testing.allocator, fresh.texts[0]), try .initText(testing.allocator, fresh.texts[1]) };
    defer for (&buffers) |*b| b.deinit();

    var opened = try Design.open(testing.allocator, "w.form.c", .{ &buffers[0], &buffers[1] });
    var d = switch (opened) {
        .design => |*d| d,
        .failed => return error.TestUnexpectedResult,
    };
    defer d.deinit();
    const before = d.session.c_names orelse return error.TestExpectedNames;
    try testing.expect(has(before.own, "w_form") and has(before.own, "W_FORM_H"));
    _ = try d.session.add(.button, 10, 10);
    const after = d.session.c_names orelse return error.TestExpectedNames;
    try testing.expect(has(after.own, "w_controls"));
    try testing.expectError(error.Clash, d.session.rename(0, "w_controls"));
}

fn has(names: []const []const u8, name: []const u8) bool {
    for (names) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}
