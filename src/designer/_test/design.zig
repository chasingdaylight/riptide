//! Tests: a design opens a form's files, or a new form where there are
//! none yet, saves into them, and says why a file gives no form; tab-order
//! mode gives places by clicks.

const std = @import("std");

const Design = @import("../Design.zig");
const tab_order_mode = @import("../tab_order_mode.zig");

const testing = std.testing;

fn pathIn(arena: std.mem.Allocator, tmp: *const testing.TmpDir, name: []const u8) ![]const u8 {
    return arena.print(".zig-cache/tmp/{s}/{s}", .{ tmp.sub_path, name });
}

test "design: a new form is written by its first save and read back" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try pathIn(a, &tmp, "w.form.zig");

    var opened = try Design.open(testing.allocator, io, path);
    var d = switch (opened) {
        .design => |*d| d,
        .failed => return error.TestUnexpectedResult,
    };
    defer d.deinit();
    try testing.expect(d.base == null);
    try testing.expect(d.hasFile(path));
    _ = try d.session.add(.button, 10, 10);
    try testing.expect(d.session.dirty());
    try testing.expectEqual(null, try d.save(io, a));
    try testing.expect(!d.session.dirty());

    var again = try Design.open(testing.allocator, io, path);
    const e = switch (again) {
        .design => |*e| e,
        .failed => return error.TestUnexpectedResult,
    };
    defer e.deinit();
    try testing.expectEqual(@as(usize, 1), e.session.controls.items.len);
    try testing.expectEqualStrings("button1", e.session.controls.items[0].name);
}

test "design: a file that is no form's, or does not read, gives why" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const other = try Design.open(testing.allocator, io, try pathIn(a, &tmp, "w.zig"));
    try testing.expect(other == .failed);
    defer testing.allocator.free(other.failed);
    try testing.expect(std.mem.endsWith(u8, other.failed, "is not a form's file: " ++ Design.form_files ++ "."));

    try tmp.dir.writeFile(io, .{ .sub_path = "bad.form.zig", .data = "not a form\n" });
    const bad = try Design.open(testing.allocator, io, try pathIn(a, &tmp, "bad.form.zig"));
    try testing.expect(bad == .failed);
    defer testing.allocator.free(bad.failed);
    try testing.expect(std.mem.endsWith(u8, bad.failed, "The file was left as it is."));
}

test "design: a form with no file is not saved, and moveTo gives it one" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var d: Design = try .initNew(testing.allocator);
    defer d.deinit();
    try testing.expectEqualStrings("The form has no file yet.", (try d.save(testing.io, arena.allocator())) orelse "");
    try testing.expect((try d.moveTo("a.txt", arena.allocator())) != null);
    try testing.expectEqual(null, try d.moveTo("a.form.c", arena.allocator()));
    try testing.expect(d.hasFile("a.form.h"));
    try testing.expectEqualStrings("a.form.c", d.sourcePath());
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
