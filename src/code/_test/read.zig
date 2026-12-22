const std = @import("std");

const Layout = @import("../Layout.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const syntax = @import("../syntax.zig");

const examples_dir = @import("build_options").examples_dir;
const testing = std.testing;

/// The form of `texts`, which must read
fn readOk(arena: std.mem.Allocator, language: syntax.Language, body: []const u8, header: []const u8) !Source {
    var diagnostic: read.Diagnostic = .{};
    return read.read(arena, language, .{ body, header }, &diagnostic) catch |err| {
        std.log.err("line {d}: {s}", .{ diagnostic.line, diagnostic.message });
        return err;
    };
}

/// Expects `texts` not to read, for a reason given on `line`
fn expectUnreadable(language: syntax.Language, body: []const u8, header: []const u8, part: Layout.Part, line: u32, message: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostic: read.Diagnostic = .{};
    try testing.expectError(error.Unreadable, read.read(arena.allocator(), language, .{ body, header }, &diagnostic));
    try testing.expectEqual(part, diagnostic.part);
    try testing.expectEqual(line, diagnostic.line);
    if (std.mem.find(u8, diagnostic.message, message) == null) {
        std.log.err("\"{s}\" does not say \"{s}\"", .{ diagnostic.message, message });
        return error.TestUnexpectedResult;
    }
}

test "the examples' forms read, and say the same in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, examples_dir, .{});
    defer dir.close(io);
    var diagnostic: read.Diagnostic = .{};
    const zig_paths = try files.paths(a, "hello/hello.form.zig");
    const zig = try files.load(a, io, dir, &zig_paths, &diagnostic);
    const c_paths = try files.paths(a, "hello/hello.form.h");
    const c = try files.load(a, io, dir, &c_paths, &diagnostic);

    try testing.expectEqualStrings("Hello from RIPTIDE", zig.form.title);
    try testing.expectEqual(340, zig.form.width);
    try testing.expectEqual(150, zig.form.height);
    try testing.expectEqual(5, zig.form.controls.len);
    try testing.expectEqualStrings("name", zig.form.controls[1].name);
    try testing.expectEqualStrings("greet", zig.form.controls[1].handlers.get(.change));
    try testing.expectEqualStrings("close", zig.form.controls[4].handlers.get(.click));
    try testing.expectEqualStrings("", zig.form.controls[2].handlers.get(.click));
    try testing.expectEqualStrings("", zig.form.prefix);

    try testing.expectEqualStrings("HELLO_", c.form.prefix);
    try testing.expectEqualStrings("HELLO_NAME", c.form.controls[1].name);
    try testing.expectEqualStrings("hello_greet", c.form.controls[1].handlers.get(.change));
    try testing.expectEqual(3, c.layout.prototypes.len);
    try testing.expectEqualStrings(zig.form.title, c.form.title);
    for (zig.form.controls, c.form.controls) |z, k| {
        try testing.expectEqual(z.kind, k.kind);
        try testing.expectEqualStrings(z.text, k.text);
        try testing.expectEqual(.{ z.x, z.y, z.width, z.height }, .{ k.x, k.y, k.width, k.height });
    }
}

test "a form's files are named by their ending" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const c = try files.paths(a, "dir/2nd-form.form.c");
    try testing.expectEqual(.c, c.language);
    try testing.expectEqualStrings("dir/2nd-form.form.h", c.paths[1]);
    try testing.expectEqualStrings("2nd-form", c.stem);
    try testing.expectEqualStrings("_2nd_form", c.name);
    const zig = try files.paths(a, "main.form.zig");
    try testing.expectEqual(.zig, zig.language);
    try testing.expectEqualStrings("", zig.paths[1]);
    try testing.expectError(error.NotAFormFile, files.paths(a, "main.zig"));
    try testing.expectError(error.NotAFormFile, files.paths(a, ".form.zig"));
}

test "comments and odd spacing are read past" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const zig = try readOk(arena.allocator(), .zig,
        \\const riptide_form = @import("riptide_form.zig");
        \\pub const Control = enum {
        \\    // the first
        \\    ok,   cancel ,
        \\};
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{.kind=.button,.text="OK",.width=88,.height=26}, // inline
        \\    // a comment of its own
        \\    .{
        \\        .kind = .button,
        \\        .x = -4,
        \\        .width   =  88 ,
        \\        .height = 26,
        \\        .click = handlers.cancel,
        \\    },
        \\}, .title = "A\tb\u{e9}" };
        \\
    , "");
    try testing.expectEqual(2, zig.form.controls.len);
    try testing.expectEqualStrings("cancel", zig.form.controls[1].name);
    try testing.expectEqual(-4, zig.form.controls[1].x);
    try testing.expectEqualStrings("A\tb\u{e9}", zig.form.title);
    try testing.expectEqual(480, zig.form.width);

    const c = try readOk(arena.allocator(), .c,
        \\#include "f.form.h"
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_OK]={.kind=RIPTIDE_BUTTON,.text=L"O\x4b \u00e9",.width=88,.height=26,.click=f_ok}, // inline
        \\};
        \\const RiptideFormDesc f_form = { .controls = f_controls, /* here */ .count = F_COUNT };
        \\
    ,
        \\#ifndef F_FORM_H
        \\#define F_FORM_H
        \\enum { F_OK, /* last */ F_COUNT };
        \\extern const RiptideFormDesc f_form;
        \\void f_ok(RiptideForm *form);
        \\#endif
        \\
    );
    try testing.expectEqualStrings("OK \u{e9}", c.form.controls[0].text);
    try testing.expectEqualStrings("f_ok", c.form.controls[0].handlers.get(.click));
    try testing.expectEqual(1, c.layout.prototypes.len);
}

test "what the reader cannot read is an error naming the line" {
    const zig_head =
        \\const riptide_form = @import("riptide_form.zig");
        \\pub const Control = enum { a };
        \\
    ;
    // a value that is not a literal
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 2 * 44, .height = 26 },
        \\} };
    , "", .body, 4, "a whole number");
    // a field the form does not have
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 88, .height = 26, .color = 3 },
        \\} };
    , "", .body, 4, "no field \"color\"");
    // a kind that does not exist
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .spinner, .width = 88, .height = 26 },
        \\} };
    , "", .body, 4, "no kind");
    // a handler that is not the handlers' file's
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 88, .height = 26, .click = other.close },
        \\} };
    , "", .body, 4, "handlers.NAME");
    // an event the kind does not have
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .label, .width = 88, .height = 26, .click = handlers.x },
        \\} };
    , "", .body, 4, "no event");
    // no size
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 88 },
        \\} };
    , "", .body, 4, "width and height");
    // a field twice
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 88, .height = 26, .width = 1 },
        \\} };
    , "", .body, 4, "twice");
    // more rows than names
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 88, .height = 26 },
        \\    .{ .kind = .button, .width = 88, .height = 26 },
        \\} };
    , "", .body, 5, "2 rows and the enumeration 1");
    // a row that is not a struct literal
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    row,
        \\} };
    , "", .body, 4, "does not read");
    // a syntax error
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = },
        \\} };
    , "", .body, 4, "syntax");
    // an enumeration's name with a value
    try expectUnreadable(.zig,
        \\pub const Control = enum(u8) { a = 1 };
        \\pub const form: riptide_form.Form = .{ .controls = &.{} };
    , "", .body, 1, "a value");
    // a string with an escape Zig does not have
    try expectUnreadable(.zig, zig_head ++
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .text = "\q", .width = 88, .height = 26 },
        \\} };
    , "", .body, 4, "escape");

    const c_header =
        \\enum {
        \\    F_A,
        \\    F_COUNT
        \\};
        \\extern const RiptideFormDesc f_form;
        \\
    ;
    const c_tail =
        \\};
        \\const RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };
        \\
    ;
    // a narrow string
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_BUTTON, .text = "OK", .width = 88, .height = 26 },
        \\
    ++ c_tail, c_header, .body, 2, "wide string");
    // a row with no designator
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    { .kind = RIPTIDE_BUTTON, .width = 88, .height = 26 },
        \\
    ++ c_tail, c_header, .body, 2, "does not read");
    // a number in hexadecimal
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_BUTTON, .width = 0x58, .height = 26 },
        \\
    ++ c_tail, c_header, .body, 2, "decimal");
    // NULL for no handler
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_BUTTON, .width = 88, .height = 26, .click = NULL },
        \\
    ++ c_tail, c_header, .body, 2, "leave the field out");
    // a row out of the enumeration's order
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_B] = { .kind = RIPTIDE_BUTTON, .width = 88, .height = 26 },
        \\    [F_A] = { .kind = RIPTIDE_BUTTON, .width = 88, .height = 26 },
        \\
    ++ c_tail,
        \\enum { F_A, F_B, F_COUNT };
        \\extern const RiptideFormDesc f_form;
    , .body, 2, "order");
    // a description that does not name the table's size
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\};
        \\const RiptideFormDesc f_form = { .controls = f_controls, .count = 1 };
    , c_header, .body, 3, "the table's size");
    // a name with a value in the header
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_BUTTON, .width = 88, .height = 26 },
        \\
    ++ c_tail,
        \\enum {
        \\    F_A = 3,
        \\    F_COUNT
        \\};
        \\extern const RiptideFormDesc f_form;
    , .header, 2, "no value");
}

test "a C form whose control and function share a name does not read" {
    const c_header =
        \\enum {
        \\    F_A,
        \\    F_B,
        \\    F_COUNT
        \\};
        \\extern const RiptideFormDesc f_form;
        \\void F_A(RiptideForm *form);
        \\
    ;
    try expectUnreadable(.c,
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_BUTTON, .width = 88, .height = 26 },
        \\    [F_B] = { .kind = RIPTIDE_BUTTON, .width = 88, .height = 26, .click = F_A },
        \\};
        \\const RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };
        \\
    , c_header, .body, 3, "names both a control and a function");
    // in Zig they are apart: Control.close and handlers.close
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    _ = try readOk(arena.allocator(), .zig,
        \\pub const Control = enum { close };
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 88, .height = 26, .click = handlers.close },
        \\} };
        \\
    , "");
}
