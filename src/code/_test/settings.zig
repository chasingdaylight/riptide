const std = @import("std");

const Session = @import("../../designer/Session.zig");
const Form = @import("../../form/Form.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

const examples_dir = @import("build_options").examples_dir;
const testing = std.testing;

fn example(arena: std.mem.Allocator, path: []const u8) !Source {
    const io = testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, examples_dir, .{});
    defer dir.close(io);
    const where = try files.paths(arena, path);
    var diagnostic: read.Diagnostic = .{};
    return files.load(arena, io, dir, &where, &diagnostic);
}

fn replace(arena: std.mem.Allocator, text: []const u8, old: []const u8, new: []const u8) ![]const u8 {
    const at = std.mem.find(u8, text, old) orelse return error.TestExpectedFound;
    return std.mem.concat(arena, u8, &.{ text[0..at], new, text[at + old.len ..] });
}

test "settings read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostic: read.Diagnostic = .{};
    const zig = try read.read(a, .zig, .{
        \\pub const Control = enum { a, b };
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .textbox, .width = 8, .height = 8, .password = true, .hidden = false },
        \\    .{ .kind = .label, .width = 8, .height = 8, .disabled = true, .alignment = .right },
        \\} };
        ,
        "",
    }, &diagnostic);
    try testing.expect(zig.form.controls[0].flags.contains(.password));
    try testing.expect(!zig.form.controls[0].flags.contains(.hidden));
    try testing.expect(zig.form.controls[1].flags.contains(.disabled));
    try testing.expectEqual(.right, zig.form.controls[1].alignment);
    const c = try read.read(a, .c, .{
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_LISTBOX, .width = 8, .height = 8, .sorted = true },
        \\    [F_B] = { .kind = RIPTIDE_LABEL, .width = 8, .height = 8, .alignment = RIPTIDE_CENTER },
        \\};
        \\const RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };
        ,
        \\enum { F_A, F_B, F_COUNT };
        \\extern const RiptideFormDesc f_form;
    }, &diagnostic);
    try testing.expect(c.form.controls[0].flags.contains(.sorted));
    try testing.expectEqual(.center, c.form.controls[1].alignment);
}

test "a setting the kind does not have, or not true or false, does not read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const head =
        \\pub const Control = enum { a };
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\
    ;
    const cases = [_]struct { row: []const u8, says: []const u8 }{
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .password = true },", .says = "cannot be \"password\"" },
        .{ .row = ".{ .kind = .button, .width = 8, .height = 8, .alignment = .center },", .says = "no alignment" },
        .{ .row = ".{ .kind = .listbox, .width = 8, .height = 8, .sorted = 1 },", .says = "true or false" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .alignment = .middle },", .says = "left, center or right" },
    };
    for (cases) |case| {
        var diagnostic: read.Diagnostic = .{};
        const text = try std.mem.concat(arena.allocator(), u8, &.{ head, case.row, "\n} };" });
        try testing.expectError(error.Unreadable, read.read(arena.allocator(), .zig, .{ text, "" }, &diagnostic));
        try testing.expect(std.mem.find(u8, diagnostic.message, case.says) != null);
    }
}

test "settings written: turned on, off, and in a new row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const controls = try a.dupe(Form.Control, source.form.controls);
        controls[1].flags.insert(.read_only);
        controls[3].alignment = .left;
        controls[4].flags.insert(.default_button);
        var added = controls[1];
        added.id = 99;
        added.name = if (zig) "notes" else "HELLO_NOTES";
        added.flags = .initMany(&.{ .multiline, .disabled });
        added.handlers = .initFill("");
        form.controls = try std.mem.concat(a, Form.Control, &.{ controls, &.{added} });
        if (form.tab_order) |ids| form.tab_order = try std.mem.concat(a, u32, &.{ ids, &.{99} });
        const texts = try write.write(a, &source, &form);
        const body = texts[0];
        try testing.expect(std.mem.find(u8, body, ".height = 23, .read_only = true, .change =") != null);
        try testing.expect(std.mem.find(u8, body, ".height = 26, .default_button = true, .click =") != null);
        try testing.expect(std.mem.find(u8, body, ".alignment =") == null);
        try testing.expect(std.mem.find(u8, body, ".height = 23, .disabled = true, .multiline = true }") != null);
        const back = try files.update(a, &source, &form);
        try testing.expect(back.form.controls[5].flags.contains(.multiline));
        // and off again: the field goes
        var off = back.form;
        const kept = try a.dupe(Form.Control, back.form.controls);
        kept[1].flags = .empty;
        off.controls = kept;
        const again = try write.write(a, &back, &off);
        try testing.expectEqualStrings(try replace(a, body, ", .read_only = true", ""), again[0]);
    }
}

test "two saves in C, the first base freed between them as the designer does" {
    var first: std.heap.ArenaAllocator = .init(testing.allocator);
    var freed = false;
    defer if (!freed) first.deinit();
    var second: std.heap.ArenaAllocator = .init(testing.allocator);
    defer second.deinit();
    const source = try example(first.allocator(), "hello/hello.form.c");
    // the designer's copy of the form
    var session: Session = try .init(testing.allocator, &source.form);
    defer session.deinit();
    try session.setFlag(1, .password, true);
    // the header does not change
    const back = try files.update(second.allocator(), &source, &session.current());
    first.deinit();
    freed = true;
    try session.setAlignment(3, .right);
    const again = try files.update(second.allocator(), &back, &session.current());
    try testing.expectEqual(.right, again.form.controls[3].alignment);
    try testing.expect(std.mem.find(u8, again.texts[1], "HELLO_GREETING") != null);
}
