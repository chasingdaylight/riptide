//! Tests: the names a C form's files and the standard header declare, which
//! its controls and handlers may not have

const std = @import("std");

const read = @import("../read.zig");
const common = @import("common.zig");

const testing = std.testing;

test "a C form's files say what they declare" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const source = try common.example(arena.allocator(), "hello/hello.form.c");
    for ([_][]const u8{ "hello_controls", "hello_form", "HELLO_FORM_H" }) |name| {
        for (source.c_names) |n| {
            if (std.mem.eql(u8, n, name)) break;
        } else return error.TestNameMissing;
    }
    const names = source.cNames();
    try testing.expect(names.standard.len > 20);
}

fn expectUnreadable(body: []const u8, header: []const u8, says: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostic: read.Diagnostic = .{};
    try testing.expectError(error.Unreadable, read.read(arena.allocator(), .c, .{ body, header }, &diagnostic));
    if (std.mem.find(u8, diagnostic.message, says) == null) {
        std.debug.print("said: {s}\n", .{diagnostic.message});
        return error.TestUnexpectedDiagnostic;
    }
}

test "a C form whose names are its files' or the standard header's does not read" {
    const header =
        \\#ifndef F_FORM_H
        \\#define F_FORM_H
        \\enum { F_A, F_COUNT };
        \\extern const RiptideFormDesc f_form;
        \\#endif
    ;
    const body = "static const RiptideControl f_controls[F_COUNT] = {\n    [F_A] = { .kind = RIPTIDE_BUTTON, .width = 8, .height = 8, .click = CLICK },\n};\nconst RiptideFormDesc f_form = { LOAD.controls = f_controls, .count = F_COUNT };";
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const replaced = struct {
        fn of(arena_: std.mem.Allocator, text: []const u8, click: []const u8, load: []const u8) ![]const u8 {
            const one = try common.replace(arena_, text, "CLICK", click);
            return common.replace(arena_, one, "LOAD", load);
        }
    }.of;
    try expectUnreadable(try replaced(a, body, "f_form", ""), header, "\"f_form\" is a name the form's files declare in C");
    try expectUnreadable(try replaced(a, body, "f_controls", ""), header, "\"f_controls\" is a name the form's files declare");
    try expectUnreadable(try replaced(a, body, "riptide_run", ""), header, "\"riptide_run\" is a name of the standard file riptide_form.h");
    try expectUnreadable(try replaced(a, body, "done", ".load = F_FORM_H, "), header, "\"F_FORM_H\" is a name the form's files declare");
    const named = try common.replace(a, try replaced(a, body, "done", ""), "[F_A]", "[RiptideForm]");
    try expectUnreadable(named, try common.replace(a, header, "F_A,", "RiptideForm,"), "\"RiptideForm\" is a name of the standard file");
}
