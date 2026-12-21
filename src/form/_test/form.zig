const std = @import("std");

const Form = @import("../Form.zig");
const file = @import("../file.zig");

fn parse(arena: std.mem.Allocator, source: [:0]const u8) !Form {
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return file.parse(arena, std.testing.allocator, source, &diagnostics);
}

test "a form file is read and written back the same" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\.{
        \\    .name = "Main",
        \\    .title = "A \"title\"",
        \\    .controls = .{
        \\        .{ .kind = .button, .name = "ok", .text = "OK", .x = -4, .y = 8, .width = 88, .height = 26, .events = .{.click} },
        \\    },
        \\}
    ;
    const form = try parse(arena, source);
    try std.testing.expectEqualStrings("Main", form.name);
    try std.testing.expectEqual(480, form.width);
    try std.testing.expectEqual(-4, form.controls[0].x);
    try std.testing.expectEqual(null, form.problem());

    var out: std.Io.Writer.Allocating = .init(arena);
    try file.write(&form, &out.writer);
    const again = try parse(arena, try arena.dupeSentinel(u8, out.written(), 0));
    try std.testing.expectEqualDeep(form, again);
}

test "a form file with an unknown field or kind is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectError(error.ParseZon, parse(arena, ".{ .name = \"A\", .colour = 1 }"));
    try std.testing.expectError(error.ParseZon, parse(arena, ".{ .name = \"A\", .controls = .{.{ .kind = .slider, .name = \"s\", .width = 1, .height = 1 }} }"));
}

test "what keeps a form from being generated" {
    const button: Form.Control = .{ .kind = .button, .name = "ok", .width = 1, .height = 1 };
    try std.testing.expect((Form{ .name = "2nd" }).problem().? == .bad_name);
    try std.testing.expect((Form{ .name = "A", .controls = &.{ button, button } }).problem().? == .duplicate_name);
    var bad = button;
    bad.name = "while";
    try std.testing.expect((Form{ .name = "A", .controls = &.{bad} }).problem().? == .bad_name);
    bad.name = "hwnd";
    try std.testing.expect((Form{ .name = "A", .controls = &.{bad} }).problem().? == .bad_name);
    bad = button;
    bad.events = &.{.change};
    try std.testing.expect((Form{ .name = "A", .controls = &.{bad} }).problem().? == .no_such_event);
    bad.events = &.{ .click, .click };
    try std.testing.expect((Form{ .name = "A", .controls = &.{bad} }).problem().? == .duplicate_event);
    bad = button;
    bad.text = "\xff";
    try std.testing.expect((Form{ .name = "A", .controls = &.{bad} }).problem().? == .bad_text);
}

test "the stem of a form file" {
    try std.testing.expectEqualStrings("main_form", file.stem("src/ui/main_form.rform"));
    try std.testing.expectEqualStrings("other", file.stem("other.txt"));
}

test "an example's form file is written as it is kept" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, @import("build_options").examples_dir, .{});
    defer dir.close(std.testing.io);
    const kept = try dir.readFileAlloc(std.testing.io, "hello/hello.rform", arena, .limited(1 << 20));
    const form = try parse(arena, try arena.dupeSentinel(u8, kept, 0));
    var out: std.Io.Writer.Allocating = .init(arena);
    try file.write(&form, &out.writer);
    try std.testing.expectEqualStrings(kept, out.written());
}

test "a form file with several events and no title" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const form: Form = .{ .name = "A", .quit_on_close = false, .controls = &.{
        .{ .kind = .textbox, .name = "t", .width = 8, .height = 8, .events = &.{ .change, .change } },
    } };
    var out: std.Io.Writer.Allocating = .init(arena);
    try file.write(&form, &out.writer);
    const again = try parse(arena, try arena.dupeSentinel(u8, out.written(), 0));
    try std.testing.expectEqualDeep(form, again);
}
