//! Tests: a form's icon, read and written in both languages, and the
//! resource script RIPTIDE writes of the forms' icons (#21)

const std = @import("std");

const Form = @import("../../form/Form.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const resources = @import("../resources.zig");

const paths = Form.resource_paths;
const testing = std.testing;

test "resources: a path's resource name, as the standard files make it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("RIPTIDE_IMG_LOGO_1_ICO", try paths.name(a, "img/Logo 1.ico"));
    try testing.expectEqualStrings("RIPTIDE____APP_ICO", try paths.name(a, "../app.ico"));
    // one underscore a character, however many bytes it takes
    try testing.expectEqualStrings("RIPTIDE__T__ICO", try paths.name(a, "\u{e9}t\u{1f600}.ico"));
    try testing.expect(paths.isPath("img/app.ICO", .icon));
    try testing.expect(paths.isPath("..\\app.ico", .icon));
    for ([_][]const u8{ "", "app.png", "/app.ico", "\\app.ico", "c:app.ico", "a\"b.ico", "app.bmp" }) |p| {
        try testing.expect(!paths.isPath(p, .icon));
    }
    try testing.expect(paths.isPath("app.bmp", .bitmap));
}

test "resources: the forms' icons, each once, by their files from the script's folder" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const top: Form = .{ .icon = "app.ico" };
    const sub: Form = .{ .icon = "../app.ico" };
    const other: Form = .{ .icon = "icons/main.ico" };
    const none: Form = .{};
    const got = try resources.collect(a, &.{ .{ .dir = "", .form = &top }, .{ .dir = "forms", .form = &other }, .{ .dir = "forms", .form = &sub }, .{ .dir = "", .form = &none } });
    const list = got.resources;
    try testing.expectEqual(3, list.len);
    try testing.expectEqualStrings("RIPTIDE_APP_ICO", list[0].name);
    try testing.expectEqualStrings("RIPTIDE____APP_ICO", list[2].name);
    try testing.expectEqualStrings("app.ico", list[2].file);
    try testing.expectEqualStrings("forms/icons/main.ico", list[1].file);
    try testing.expectEqualStrings(
        \\// The icons the forms name, written by RIPTIDE (`riptide resources`)
        \\// whenever a form is saved: it is written again, not edited.
        \\RIPTIDE_APP_ICO ICON "app.ico"
        \\RIPTIDE_ICONS_MAIN_ICO ICON "forms/icons/main.ico"
        \\RIPTIDE____APP_ICO ICON "app.ico"
        \\
    , try resources.script(a, list));
    // one name, two files
    const clash = try resources.collect(a, &.{ .{ .dir = "", .form = &top }, .{ .dir = "forms", .form = &top } });
    try testing.expectEqualStrings("RIPTIDE_APP_ICO", clash.clash.name);
    try testing.expectEqualStrings("forms/app.ico", clash.clash.b);
    try testing.expectEqualStrings("a/c.ico", try resources.joined(a, "a/b", "./../c.ico"));
    try testing.expectEqualStrings("../c.ico", try resources.joined(a, "", "../c.ico"));
}

test "resources: a form's icon reads and is written in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "w.form.zig", "w.form.c" }, [_][]const u8{ ".icon = \"res/w.ico\"", ".icon = L\"res/w.ico\"" }) |name, written| {
        const where = try files.paths(a, name);
        const source = try files.new(a, &where);
        var form = source.form;
        form.icon = "res/w.ico";
        const with = try files.update(a, &source, &form);
        try testing.expectEqualStrings("res/w.ico", with.form.icon);
        try testing.expect(std.mem.find(u8, with.texts[0], written) != null);
        form.icon = "";
        const without = try files.update(a, &with, &form);
        try testing.expectEqualStrings("", without.form.icon);
        try testing.expect(std.mem.find(u8, without.texts[0], ".icon") == null);
    }
    var diagnostic: read.Diagnostic = .{};
    const bad = "pub const Control = enum {};\npub const form: riptide_form.Form = .{ .icon = \"app.png\", .controls = &.{} };";
    try testing.expectError(error.Unreadable, read.read(a, .zig, .{ bad, "" }, &diagnostic));
    try testing.expect(std.mem.find(u8, diagnostic.message, "the icon is not the path of an .ico file") != null);
}

test "resources: the script takes in the forms of the project's folders but those it skips" {
    const covers = @import("../resource_script.zig").covers;
    try testing.expect(covers("C:\\p", "C:\\p\\a.form.zig"));
    try testing.expect(covers("C:\\p\\", "c:\\P\\ui\\a.form.zig"));
    try testing.expect(!covers("C:\\p", "C:\\pq\\a.form.zig"));
    try testing.expect(!covers("C:\\p", "C:\\p\\.zig-cache\\tmp\\a.form.zig"));
    try testing.expect(!covers("C:\\p", "C:\\p\\zig-out\\a.form.zig"));
    try testing.expect(!covers("/p", "/q/a.form.zig"));
}
