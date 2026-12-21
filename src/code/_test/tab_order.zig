const std = @import("std");

const Form = @import("../../form/Form.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");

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

/// `text` with its one `old` replaced by `new`
fn replace(arena: std.mem.Allocator, text: []const u8, old: []const u8, new: []const u8) ![]const u8 {
    const at = std.mem.find(u8, text, old) orelse return error.TestExpectedFound;
    if (std.mem.find(u8, text[at + 1 ..], old) != null) return error.TestExpectedOnce;
    return std.mem.concat(arena, u8, &.{ text[0..at], new, text[at + old.len ..] });
}

/// Expects the source with `old` replaced by `new` not to read, saying `message`
fn expectUnreadable(source: *const Source, part: usize, old: []const u8, new: []const u8, message: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var texts = source.texts;
    texts[part] = try replace(arena.allocator(), texts[part], old, new);
    var diagnostic: read.Diagnostic = .{};
    try testing.expectError(error.Unreadable, read.read(arena.allocator(), source.language, texts, &diagnostic));
    if (std.mem.find(u8, diagnostic.message, message) == null) {
        std.log.err("\"{s}\" does not say \"{s}\"", .{ diagnostic.message, message });
        return error.TestUnexpectedResult;
    }
}

const zig_list = ".tab_order = riptide_form.tabOrder(Control, &.{ .prompt, .name, .loud, .greeting, .close })";
const c_list = ".tab_order = (const int[]){HELLO_PROMPT, HELLO_NAME, HELLO_LOUD, HELLO_GREETING, HELLO_CLOSE}";

test "the examples' tab orders read as the controls' IDs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const source = try example(a, path);
        try testing.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 4 }, source.form.tab_order orelse return error.TestExpectedTabOrder);
    }
}

test "a tab order that is not each control once does not read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    try expectUnreadable(&zig, 0, ".loud, .greeting", ".loud, .nobody", "the tab order names nobody, which is no control");
    try expectUnreadable(&zig, 0, ".loud, .greeting", ".loud, .loud", "the tab order names loud twice");
    try expectUnreadable(&zig, 0, ".loud, .greeting, .close", ".loud, .close", "the tab order leaves out greeting");
    try expectUnreadable(&zig, 0, zig_list, ".tab_order = &.{ .prompt }", "the tab order is riptide_form.tabOrder(Control, &.{ .NAME, ... })");
    try expectUnreadable(&zig, 0, zig_list, zig_list ++ ",\n    .tab_count = 5", "Zig's form has no field \"tab_count\"");

    const c = try example(a, "hello/hello.form.c");
    try expectUnreadable(&c, 0, "HELLO_LOUD, HELLO_GREETING", "HELLO_LOUD, HELLO_NOBODY", "the tab order names HELLO_NOBODY, which is no control");
    try expectUnreadable(&c, 0, ".tab_count = 5", ".tab_count = 4", "the tab order names 5 controls, so .tab_count = 5");
    try expectUnreadable(&c, 0, "    .tab_count = 5,\n", "", "the form's tab order has its count, .tab_count = 5");
    try expectUnreadable(&c, 0, c_list ++ ",\n", "", "the form has no tab order for .tab_count to count");
    try expectUnreadable(&c, 0, "(const int[])", "(int[])", "the tab order is (const int[]){NAME, ...}");
}

test "a form without a tab order gets one when it needs it, and loses it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    // the example without its list
    var texts = zig.texts;
    texts[0] = try replace(a, texts[0], "    " ++ zig_list ++ ",\n", "");
    var diagnostic: read.Diagnostic = .{};
    const bare = try read.read(a, .zig, texts, &diagnostic);
    try testing.expectEqual(null, bare.form.tab_order);
    var form = bare.form;
    form.tab_order = &.{ 4, 1, 0, 2, 3 };
    const listed = try files.update(a, &bare, &form);
    try testing.expectEqualStrings(try replace(a, texts[0], "    },\n};", "    },\n    .tab_order = riptide_form.tabOrder(Control, &.{ .close, .name, .prompt, .loud, .greeting }),\n};"), listed.texts[0]);
    form.tab_order = null;
    try testing.expectEqualStrings(texts[0], (try files.update(a, &listed, &form)).texts[0]);

    const c = try example(a, "hello/hello.form.c");
    var c_texts = c.texts;
    c_texts[0] = try replace(a, c_texts[0], "    " ++ c_list ++ ",\n    .tab_count = 5,\n", "");
    const c_bare = try read.read(a, .c, c_texts, &diagnostic);
    form = c_bare.form;
    form.tab_order = &.{ 4, 1, 0, 2, 3 };
    const c_listed = try files.update(a, &c_bare, &form);
    try testing.expectEqualStrings(try replace(a, c_texts[0], "    .count = HELLO_COUNT,\n", "    .count = HELLO_COUNT,\n    .tab_order = (const int[]){HELLO_CLOSE, HELLO_NAME, HELLO_PROMPT, HELLO_LOUD, HELLO_GREETING},\n    .tab_count = 5,\n"), c_listed.texts[0]);
}

test "a control taken out leaves the tab order, and C's count follows" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const c = try example(a, "hello/hello.form.c");
    const k = c.form.controls;
    var form = c.form;
    form.controls = &.{ k[0], k[1], k[2], k[4] };
    form.tab_order = &.{ k[0].id, k[1].id, k[2].id, k[4].id };
    const written = try files.update(a, &c, &form);
    try testing.expect(std.mem.find(u8, written.texts[0], "(const int[]){HELLO_PROMPT, HELLO_NAME, HELLO_LOUD, HELLO_CLOSE},\n    .tab_count = 4,\n") != null);
}

test "a tab order on lines of its own keeps its comments with their names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    var texts = zig.texts;
    const lines = ".tab_order = riptide_form.tabOrder(Control, &.{\n        .prompt,\n        .name,\n        // the box after the name\n        .loud, // a box\n        .greeting,\n        .close,\n    })";
    texts[0] = try replace(a, texts[0], zig_list, lines);
    var diagnostic: read.Diagnostic = .{};
    const source = try read.read(a, .zig, texts, &diagnostic);
    var form = source.form;
    const cs = try a.dupe(Form.Control, form.controls);
    cs[2].name = "upper";
    form.controls = cs;
    form.tab_order = &.{ 0, 1, 3, 4, 2 };
    const written = try files.update(a, &source, &form);
    const want = ".tab_order = riptide_form.tabOrder(Control, &.{\n        .prompt,\n        .name,\n        .greeting,\n        .close,\n        // the box after the name\n        .upper, // a box\n    })";
    try testing.expect(std.mem.find(u8, written.texts[0], want) != null);
}

test "saves one after another keep the tab order by the session's IDs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    const z = zig.form.controls;
    var form = zig.form;
    form.controls = &.{ z[0], z[1], z[2], z[4], z[3] };
    // the rows move; the tab order stays
    const one = try files.update(a, &zig, &form);
    form = one.form;
    const o = one.form.controls;
    form.tab_order = &.{ o[3].id, o[1].id, o[0].id, o[2].id, o[4].id };
    const two = try files.update(a, &one, &form);
    try testing.expect(std.mem.find(u8, two.texts[0], "&.{ .close, .name, .prompt, .loud, .greeting })") != null);
    form = two.form;
    var dup = two.form.controls[2];
    dup.id = 99;
    dup.name = "checkbox1";
    const cs = try std.mem.concat(a, Form.Control, &.{ two.form.controls, &.{dup} });
    form.controls = cs;
    form.tab_order = try std.mem.concat(a, u32, &.{ two.form.tab_order orelse return error.TestExpectedTabOrder, &.{99} });
    const three = try files.update(a, &two, &form);
    try testing.expect(std.mem.find(u8, three.texts[0], "&.{ .close, .name, .prompt, .loud, .greeting, .checkbox1 })") != null);
}
