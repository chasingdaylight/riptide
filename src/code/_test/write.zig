const std = @import("std");

const Form = @import("../../form/Form.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

const examples_dir = @import("build_options").examples_dir;
const testing = std.testing;

/// An example's form, read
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

/// The form's controls, to change
fn controls(arena: std.mem.Allocator, source: *const Source) ![]Form.Control {
    return arena.dupe(Form.Control, source.form.controls);
}

/// Writes `form` into `source`, expects `body` and `header`, and that they read back as `form`
fn expectWritten(arena: std.mem.Allocator, source: *const Source, form: *const Form, body: []const u8, header: []const u8) !void {
    const texts = try write.write(arena, source, form);
    try testing.expectEqualStrings(body, texts[0]);
    try testing.expectEqualStrings(header, texts[1]);
    _ = try files.update(arena, source, form);
}

test "a form written unchanged is its file byte for byte" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const source = try example(a, path);
        const texts = try write.write(a, &source, &source.form);
        try testing.expectEqualStrings(source.texts[0], texts[0]);
        try testing.expectEqualStrings(source.texts[1], texts[1]);
    }
}

test "a changed value replaces that value alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    var form = zig.form;
    const cs = try controls(a, &zig);
    cs[0].x = -20;
    cs[0].text = "Name \"\u{e9}\":";
    cs[2].name = "upper";
    form.controls = cs;
    var body = try replace(a, zig.texts[0], ".text = \"Your name:\", .x = 16", ".text = \"Name \\\"\u{e9}\\\":\", .x = -20");
    body = try replace(a, body, "name, loud, greeting", "name, upper, greeting");
    body = try replace(a, body, ".loud, .greeting", ".upper, .greeting");
    try expectWritten(a, &zig, &form, body, "");

    const c = try example(a, "hello/hello.form.c");
    form = c.form;
    const ccs = try controls(a, &c);
    ccs[0].text = "Name \"\u{e9}\":";
    ccs[2].name = "HELLO_UPPER";
    form.controls = ccs;
    body = try replace(a, c.texts[0], "L\"Your name:\"", "L\"Name \\\"\\u00e9\\\":\"");
    body = try replace(a, body, "[HELLO_LOUD]", "[HELLO_UPPER]");
    body = try replace(a, body, "HELLO_LOUD, HELLO_GREETING", "HELLO_UPPER, HELLO_GREETING");
    const header = try replace(a, c.texts[1], "HELLO_LOUD,", "HELLO_UPPER,");
    try expectWritten(a, &c, &form, body, header);
}

test "the form's title and size" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    var form = zig.form;
    form.title = "Hi";
    form.width = 400;
    var body = try replace(a, zig.texts[0], "\"Hello from RIPTIDE\"", "\"Hi\"");
    body = try replace(a, body, ".width = 340", ".width = 400");
    try expectWritten(a, &zig, &form, body, "");
}

test "the form's minimum size: changed, taken out and added" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const source = try example(a, path);
        var form = source.form;
        form.min_width = 300;
        form.min_height = 0;
        var body = try replace(a, source.texts[0], ".min_width = 340", ".min_width = 300");
        body = try replace(a, body, "    .min_height = 150,\n", "");
        try expectWritten(a, &source, &form, body, source.texts[1]);

        // one the form did not have comes after its size
        const written = try files.update(a, &source, &form);
        form.min_width = 0;
        form.min_height = 120;
        body = try replace(a, body, ".min_width = 300,\n", ".min_height = 120,\n");
        try expectWritten(a, &written, &form, body, source.texts[1]);
    }
}

test "a handler set and cleared" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    var form = zig.form;
    const cs = try controls(a, &zig);
    cs[2].handlers.set(.click, "toggle");
    cs[4].handlers.set(.click, "");
    form.controls = cs;
    var body = try replace(a, zig.texts[0], ".width = 120, .height = 20 },", ".width = 120, .height = 20, .click = handlers.toggle },");
    body = try replace(a, body, ", .click = handlers.close", "");
    try expectWritten(a, &zig, &form, body, "");

    // C declares the new handler and drops the one no row names
    const c = try example(a, "hello/hello.form.c");
    form = c.form;
    const ccs = try controls(a, &c);
    ccs[2].handlers.set(.click, "hello_toggle");
    ccs[4].handlers.set(.click, "");
    form.controls = ccs;
    body = try replace(a, c.texts[0], ".width = 120, .height = 20 },", ".width = 120, .height = 20, .click = hello_toggle },");
    body = try replace(a, body, ", .click = hello_close", "");
    const header = try replace(a, c.texts[1], "void hello_close(RiptideForm *form);\n", "void hello_toggle(RiptideForm *form);\n");
    try expectWritten(a, &c, &form, body, header);
}

test "a control added, removed and moved takes its row, name and comments" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    const z = zig.form.controls;
    var form = zig.form;
    // the check box, with its comment, goes first; the label goes; a button comes last
    const button: Form.Control = .{ .id = 99, .kind = .button, .name = "ok", .text = "OK", .x = 1, .y = 2, .width = 88, .height = 26, .handlers = .init(.{ .click = "ok", .change = "", .select = "" }) };
    form.controls = &.{ z[2], z[0], z[1], z[4], button };
    // the tab order is its own: the check box after Close
    form.tab_order = &.{ z[0].id, z[1].id, z[4].id, z[2].id, button.id };
    const rows = zig.texts[0];
    const loud_row = "        // read when the name changes; a click alone does nothing\n        .{ .kind = .checkbox, .text = \"In capitals\", .x = 100, .y = 50, .width = 120, .height = 20 },\n";
    const greeting_row = "        .{ .kind = .label, .text = \"Hello!\", .x = 16, .y = 84, .width = 308, .height = 20, .alignment = .center },\n";
    var body = try replace(a, rows, loud_row, "");
    body = try replace(a, body, greeting_row, "");
    body = try replace(a, body, "    .controls = &.{\n", "    .controls = &.{\n" ++ loud_row);
    body = try replace(a, body, "handlers.close },\n", "handlers.close },\n        .{ .kind = .button, .text = \"OK\", .x = 1, .y = 2, .width = 88, .height = 26, .click = handlers.ok },\n");
    body = try replace(a, body, "enum { prompt, name, loud, greeting, close }", "enum { loud, prompt, name, close, ok }");
    body = try replace(a, body, ".prompt, .name, .loud, .greeting, .close", ".prompt, .name, .close, .loud, .ok");
    try expectWritten(a, &zig, &form, body, "");

    const c = try example(a, "hello/hello.form.c");
    const k = c.form.controls;
    form = c.form;
    var c_button = button;
    c_button.name = "HELLO_OK";
    c_button.handlers.set(.click, "hello_ok");
    form.controls = &.{ k[2], k[0], k[1], k[4], c_button };
    form.tab_order = &.{ k[0].id, k[1].id, k[4].id, k[2].id, c_button.id };
    const c_loud = "    // read when the name changes; a click alone does nothing\n    [HELLO_LOUD] = { .kind = RIPTIDE_CHECKBOX, .text = L\"In capitals\", .x = 100, .y = 50, .width = 120, .height = 20 },\n";
    body = try replace(a, c.texts[0], c_loud, "");
    body = try replace(a, body, "    [HELLO_GREETING] = { .kind = RIPTIDE_LABEL, .text = L\"Hello!\", .x = 16, .y = 84, .width = 308, .height = 20, .alignment = RIPTIDE_CENTER },\n", "");
    body = try replace(a, body, "[HELLO_COUNT] = {\n", "[HELLO_COUNT] = {\n" ++ c_loud);
    body = try replace(a, body, ".click = hello_close },\n", ".click = hello_close },\n    [HELLO_OK] = { .kind = RIPTIDE_BUTTON, .text = L\"OK\", .x = 1, .y = 2, .width = 88, .height = 26, .click = hello_ok },\n");
    body = try replace(a, body, "HELLO_PROMPT, HELLO_NAME, HELLO_LOUD, HELLO_GREETING, HELLO_CLOSE", "HELLO_PROMPT, HELLO_NAME, HELLO_CLOSE, HELLO_LOUD, HELLO_OK");
    var header = try replace(a, c.texts[1], "    // read when the name changes; a click alone does nothing\n    HELLO_LOUD,\n", "");
    header = try replace(a, header, "    HELLO_GREETING,\n", "");
    header = try replace(a, header, "enum {\n", "enum {\n    // read when the name changes; a click alone does nothing\n    HELLO_LOUD,\n");
    header = try replace(a, header, "    HELLO_CLOSE,\n", "    HELLO_CLOSE,\n    HELLO_OK,\n");
    header = try replace(a, header, "void hello_close(RiptideForm *form);\n", "void hello_close(RiptideForm *form);\nvoid hello_ok(RiptideForm *form);\n");
    try expectWritten(a, &c, &form, body, header);
}

test "a new form is written into the template" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const controls_: []const Form.Control = &.{
        .{ .id = 1, .kind = .label, .name = "hint", .text = "Hi", .width = 80, .height = 20 },
        .{ .id = 2, .kind = .button, .name = "go", .x = 5, .width = 88, .height = 26, .handlers = .init(.{ .click = "go", .change = "", .select = "" }) },
    };
    const zig_where = try files.paths(a, "new.form.zig");
    const zig = try files.new(a, &zig_where);
    const form: Form = .{ .title = "New", .width = 200, .height = 100, .controls = controls_ };
    const written = try files.update(a, &zig, &form);
    try testing.expectEqualStrings(
        \\//! The form new, made with RIPTIDE: the designer reads and edits
        \\//! this file.
        \\
        \\const riptide_form = @import("riptide_form.zig");
        \\const handlers = @import("new.zig");
        \\
        \\pub const Control = enum {
        \\    hint,
        \\    go,
        \\};
        \\
        \\pub const form: riptide_form.Form = .{
        \\    .title = "New",
        \\    .width = 200,
        \\    .height = 100,
        \\    .controls = &.{
        \\        .{ .kind = .label, .text = "Hi", .x = 0, .y = 0, .width = 80, .height = 20 },
        \\        .{ .kind = .button, .x = 5, .y = 0, .width = 88, .height = 26, .click = handlers.go },
        \\    },
        \\};
        \\
    , written.texts[0]);
    try testing.expectEqual(2, written.form.controls[1].id);

    const c_where = try files.paths(a, "new.form.c");
    const c = try files.new(a, &c_where);
    var c_form = form;
    c_form.controls = &.{
        .{ .id = 1, .kind = .label, .name = "NEW_HINT", .text = "Hi", .width = 80, .height = 20 },
        .{ .id = 2, .kind = .button, .name = "NEW_GO", .x = 5, .width = 88, .height = 26, .handlers = .init(.{ .click = "new_go", .change = "", .select = "" }) },
    };
    const c_written = try files.update(a, &c, &c_form);
    try testing.expectEqualStrings(
        \\// The form new, made with RIPTIDE: the designer reads and
        \\// edits this file and new.form.h.
        \\#include "new.form.h"
        \\
        \\static const RiptideControl new_controls[NEW_COUNT] = {
        \\    [NEW_HINT] = { .kind = RIPTIDE_LABEL, .text = L"Hi", .x = 0, .y = 0, .width = 80, .height = 20 },
        \\    [NEW_GO] = { .kind = RIPTIDE_BUTTON, .x = 5, .y = 0, .width = 88, .height = 26, .click = new_go },
        \\};
        \\
        \\const RiptideFormDesc new_form = {
        \\    .title = L"New",
        \\    .width = 200,
        \\    .height = 100,
        \\    .controls = new_controls,
        \\    .count = NEW_COUNT,
        \\};
        \\
    , c_written.texts[0]);
    try testing.expectEqualStrings(
        \\// The form new, made with RIPTIDE: the designer reads and
        \\// edits this file and new.form.c.
        \\#ifndef NEW_FORM_H
        \\#define NEW_FORM_H
        \\
        \\#include "riptide_form.h"
        \\
        \\enum {
        \\    NEW_HINT,
        \\    NEW_GO,
        \\    NEW_COUNT
        \\};
        \\
        \\extern const RiptideFormDesc new_form;
        \\
        \\void new_go(RiptideForm *form);
        \\
        \\#endif // NEW_FORM_H
        \\
    , c_written.texts[1]);
}

test "a form without controls" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig = try example(a, "hello/hello.form.zig");
    var form = zig.form;
    form.controls = &.{};
    form.tab_order = null;
    const empty = try files.update(a, &zig, &form);
    try testing.expect(std.mem.find(u8, empty.texts[0], "pub const Control = enum {};\n") != null);
    try testing.expect(std.mem.find(u8, empty.texts[0], "    .controls = &.{},\n") != null);
    try testing.expect(std.mem.find(u8, empty.texts[0], "tab_order") == null);
    // and one again
    form.controls = zig.form.controls[0..1];
    const one = try files.update(a, &empty, &form);
    try testing.expect(std.mem.find(u8, one.texts[0], "pub const Control = enum {\n    prompt,\n};\n") != null);

    const c = try example(a, "hello/hello.form.c");
    form = c.form;
    form.controls = &.{};
    form.tab_order = null;
    const c_empty = try files.update(a, &c, &form);
    try testing.expect(std.mem.find(u8, c_empty.texts[0], "[HELLO_COUNT] = {};\n") != null);
    try testing.expect(std.mem.find(u8, c_empty.texts[1], "enum {\n    HELLO_COUNT\n};\n") != null);
    try testing.expect(std.mem.find(u8, c_empty.texts[1], "hello_close") == null);
    try testing.expect(std.mem.find(u8, c_empty.texts[0], "tab_") == null);
}
