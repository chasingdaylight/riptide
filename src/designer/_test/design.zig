//! Tests: a design opens the form in its files' buffers, writes its
//! changes into them, and says why a text gives no form; tab-order mode
//! gives places by clicks.

const std = @import("std");

const text = @import("rstd").text;

const Design = @import("../Design.zig");
const files = @import("../../code/files.zig");
const tab_order_mode = @import("../tab_order_mode.zig");

const testing = std.testing;

/// A buffer of the template's text for a new form whose file is `path`.
fn template(arena: std.mem.Allocator, path: []const u8) !text.Buffer {
    const where = try files.paths(arena, path);
    return .initText(testing.allocator, (try files.new(arena, &where)).texts[0]);
}

test "design: a new form's file is the template's text, which its changes go into" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buf = try template(a, "w.form.zig");
    defer buf.deinit();

    var opened = try Design.open(testing.allocator, "w.form.zig", .{ &buf, null });
    var d = switch (opened) {
        .design => |*d| d,
        .failed => return error.TestUnexpectedResult,
    };
    defer d.deinit();
    try testing.expect(d.hasFile("w.form.zig"));
    try testing.expect(!d.dirty());
    _ = try d.session.add(.button, 10, 10);
    try testing.expect(d.dirty());
    const written = try buf.slice(a, .{ .min = 0, .max = buf.len() });
    try testing.expect(std.mem.find(u8, written, ".kind = .button") != null);
    buf.markSaved();
    try testing.expect(!d.dirty());

    var again = try Design.open(testing.allocator, "w.form.zig", .{ &buf, null });
    const e = switch (again) {
        .design => |*e| e,
        .failed => return error.TestUnexpectedResult,
    };
    defer e.deinit();
    try testing.expectEqual(@as(usize, 1), e.session.controls.items.len);
    try testing.expectEqualStrings("button1", e.session.controls.items[0].name);
}

test "design: a file that is no form's, or does not read, gives why" {
    const other = try Design.open(testing.allocator, "w.zig", .{ null, null });
    try testing.expect(other == .failed);
    defer testing.allocator.free(other.failed);
    try testing.expect(std.mem.endsWith(u8, other.failed, "is not a form's file: " ++ Design.form_files ++ "."));

    var buf: text.Buffer = try .initText(testing.allocator, "not a form\n");
    defer buf.deinit();
    const bad = try Design.open(testing.allocator, "bad.form.zig", .{ &buf, null });
    try testing.expect(bad == .failed);
    defer testing.allocator.free(bad.failed);
    try testing.expect(std.mem.startsWith(u8, bad.failed, "bad.form.zig, line "));
}

test "design: moveTo gives a form files, whose texts it is tied to after" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d: Design = try .initNew(testing.allocator);
    defer d.deinit();
    _ = try d.session.add(.button, 10, 10);
    try testing.expect(!d.session.canUndo());
    try testing.expect((try d.moveTo("a.txt", a)) == .why);
    const texts = switch (try d.moveTo("a.form.c", a)) {
        .texts => |t| t,
        .why => return error.TestUnexpectedResult,
    };
    try testing.expect(d.hasFile("a.form.h"));
    try testing.expectEqualStrings("a.form.c", d.sourcePath());
    var buffers: [2]text.Buffer = .{ try .initText(testing.allocator, texts[0]), try .initText(testing.allocator, texts[1]) };
    defer for (&buffers) |*b| b.deinit();
    try testing.expectEqual(null, try d.tie(.{ &buffers[0], &buffers[1] }));
    try testing.expectEqualStrings("button1", d.session.controls.items[0].name);
    _ = try d.session.add(.label, 10, 60);
    try testing.expect(try d.session.undo());
    try testing.expectEqual(@as(usize, 1), d.session.controls.items.len);
}

test "tab-order mode: clicks give the controls their places in turn" {
    var d: Design = try .initNew(testing.allocator);
    defer d.deinit();
    _ = try d.session.add(.button, 10, 10);
    _ = try d.session.add(.button, 10, 60);
    const before = d.changes;
    tab_order_mode.toggle(&d);
    try testing.expect(d.tab_order);
    try testing.expect(d.changes != before);
    try testing.expectEqual(@as(usize, 0), d.session.selection.items.items.len);

    // the second button's number is where it sits; clicking it makes it first
    const second = d.session.controls.items[1];
    try testing.expect(try tab_order_mode.click(&d, second.x + 2, second.y + 2));
    const at = try tab_order_mode.places(testing.allocator, &d);
    defer testing.allocator.free(at);
    try testing.expectEqualSlices(usize, &.{ 2, 1 }, at);
    try testing.expect(!try tab_order_mode.click(&d, 400, 400));

    tab_order_mode.leave(&d);
    try testing.expect(!d.tab_order);
}
