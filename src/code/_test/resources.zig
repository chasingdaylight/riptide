//! Tests: a form's icon, read and written in both languages, and the
//! resource script RIPTIDE writes of the forms' icons (#21)

const std = @import("std");

const Form = @import("../../form/Form.zig");
const common = @import("common.zig");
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
        \\// The icons and images the forms name, written by RIPTIDE (`riptide resources`)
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

test "resources: a picture's image reads, is written in both languages, and goes into the script" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "p.form.zig", "p.form.c" }, [_][]const u8{ ".image = \"img/logo.bmp\"", ".image = L\"img/logo.bmp\"" }) |name, written| {
        const where = try files.paths(a, name);
        const source = try files.new(a, &where);
        var form = source.form;
        const picture: Form.Control = .{ .id = 1, .kind = .picture, .name = if (std.mem.endsWith(u8, name, ".c")) "P_LOGO" else "logo", .image = "img/logo.bmp", .width = 32, .height = 32 };
        form.controls = &.{picture};
        const with = try files.update(a, &source, &form);
        try testing.expectEqualStrings("img/logo.bmp", with.form.controls[0].image);
        try testing.expect(std.mem.find(u8, with.texts[0], written) != null);
        var changed = with.form;
        var row = changed.controls[0];
        row.image = "";
        changed.controls = &.{row};
        const without = try files.update(a, &with, &changed);
        try testing.expectEqualStrings("", without.form.controls[0].image);
        try testing.expect(std.mem.find(u8, without.texts[0], ".image") == null);
    }
    // only a picture or a button shows an image, and only an .ico or a .bmp file
    const button: Form.Control = .{ .kind = .button, .name = "b", .image = "a.ico", .width = 1, .height = 1 };
    try testing.expect(Form.controlProblem(&button) == null);
    const label: Form.Control = .{ .kind = .label, .name = "l", .image = "a.ico", .width = 1, .height = 1 };
    try testing.expectEqualStrings("l", (Form.controlProblem(&label) orelse return error.TestUnexpectedResult).no_image);
    const png: Form.Control = .{ .kind = .picture, .name = "p", .image = "a.png", .width = 1, .height = 1 };
    try testing.expectEqualStrings("p", (Form.controlProblem(&png) orelse return error.TestUnexpectedResult).bad_image);

    const form: Form = .{ .icon = "app.ico", .controls = &.{
        .{ .kind = .picture, .name = "a", .image = "logo.bmp", .width = 1, .height = 1 },
        .{ .kind = .picture, .name = "b", .image = "app.ico", .width = 1, .height = 1 },
    } };
    const got = try resources.collect(a, &.{.{ .dir = "", .form = &form }});
    try testing.expectEqualStrings(
        \\// The icons and images the forms name, written by RIPTIDE (`riptide resources`)
        \\// whenever a form is saved: it is written again, not edited.
        \\RIPTIDE_APP_ICO ICON "app.ico"
        \\RIPTIDE_LOGO_BMP BITMAP "logo.bmp"
        \\
    , try resources.script(a, got.resources));
}

test "resources: the example's resources.rc is the one RIPTIDE writes of its forms" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var named: std.ArrayList(resources.Named) = .empty;
    for ([_][]const u8{ "hello/clear.form.c", "hello/clear.form.zig", "hello/hello.form.c", "hello/hello.form.zig" }) |path| {
        const source = try common.example(a, path);
        const form = try a.create(Form);
        form.* = source.form;
        try named.append(a, .{ .dir = "", .form = form });
    }
    const got = try resources.collect(a, named.items);
    var dir = try std.Io.Dir.cwd().openDir(testing.io, common.examples_dir, .{});
    defer dir.close(testing.io);
    const written = try dir.readFileAlloc(testing.io, "hello/resources.rc", a, .limited(1 << 16));
    try testing.expectEqualStrings(written, try resources.script(a, got.resources));
}
