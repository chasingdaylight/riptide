const std = @import("std");

const Form = @import("../../form/Form.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

const testing = std.testing;

const common = @import("common.zig");
const example = common.example;

const Item = Form.menus.Item;

/// A File menu with two items, with shortcuts, and a separator, and a Help menu with a submenu
fn sample(zig: bool) [7]Item {
    const close = if (zig) "close" else "hello_close";
    const greet = if (zig) "greet" else "hello_greet";
    return .{
        .{ .text = "File", .letter = 'F' },
        .{ .depth = 1, .text = "Greet again", .letter = 'G', .shortcut = .{ .key = .f5 }, .click = greet },
        .{ .depth = 1, .separator = true },
        .{ .depth = 1, .text = "Close", .letter = 'C', .shortcut = .{ .key = .w, .ctrl = true, .shift = true }, .click = close },
        .{ .text = "Help", .letter = 'H' },
        .{ .depth = 1, .text = "More" },
        .{ .depth = 2, .text = "About \"hello\"", .click = greet },
    };
}

test "a menu, written and read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        var source = try example(a, path);
        // from none, to be sure of what is added
        var form = source.form;
        form.menu = &.{};
        source = try files.update(a, &source, &form);
        const items = sample(zig);
        form.menu = &items;
        try testing.expectEqual(null, form.problem());
        const texts = try write.write(a, &source, &form);
        const written = if (zig)
            \\    .menu = &.{
            \\        .{ .text = "File", .letter = 'F', .items = &.{
            \\            .{ .text = "Greet again", .letter = 'G', .shortcut = .{ .key = .f5 }, .click = handlers.greet },
            \\            .{ .separator = true },
            \\            .{ .text = "Close", .letter = 'C', .shortcut = .{ .key = .w, .ctrl = true, .shift = true }, .click = handlers.close },
            \\        } },
            \\        .{ .text = "Help", .letter = 'H', .items = &.{
            \\            .{ .text = "More", .items = &.{
            \\                .{ .text = "About \"hello\"", .click = handlers.greet },
            \\            } },
            \\        } },
            \\    },
            \\
        else
            \\    .menu = (const RiptideMenuItem[]){
            \\        { .text = L"File", .letter = 'F', .items = (const RiptideMenuItem[]){
            \\            { .text = L"Greet again", .letter = 'G', .shortcut = { .key = RIPTIDE_KEY_F5 }, .click = hello_greet },
            \\            { .separator = true },
            \\            { .text = L"Close", .letter = 'C', .shortcut = { .key = RIPTIDE_KEY_W, .ctrl = true, .shift = true }, .click = hello_close },
            \\        }, .count = 3 },
            \\        { .text = L"Help", .letter = 'H', .items = (const RiptideMenuItem[]){
            \\            { .text = L"More", .items = (const RiptideMenuItem[]){
            \\                { .text = L"About \"hello\"", .click = hello_greet },
            \\            }, .count = 1 },
            \\        }, .count = 1 },
            \\    },
            \\    .menu_count = 2,
            \\
        ;
        if (std.mem.find(u8, texts[0], written) == null) {
            std.log.err("{s}", .{texts[0]});
            return error.TestExpectedFound;
        }
        const back = try files.update(a, &source, &form);
        try testing.expect(Form.menus.same(&items, back.form.menu));
        // a changed item writes the menu again; none takes it out
        var changed = items;
        changed[3].text = "Quit";
        changed[3].letter = 'Q';
        form.menu = &changed;
        const again = try files.update(a, &back, &form);
        try testing.expectEqualStrings("Quit", again.form.menu[3].text);
        form.menu = &.{};
        const gone = try files.update(a, &again, &form);
        try testing.expectEqualStrings(source.texts[0], gone.texts[0]);
        try testing.expectEqualStrings(source.texts[1], gone.texts[1]);
    }
}

test "a C form declares its menu's handlers" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = try example(a, "hello/hello.form.c");
    var form = source.form;
    const items = [_]Item{ .{ .text = "File" }, .{ .depth = 1, .text = "Save", .letter = 'S', .click = "hello_save" } };
    form.menu = &items;
    const back = try files.update(a, &source, &form);
    try testing.expect(std.mem.find(u8, back.texts[1], "void hello_save(RiptideForm *form);\n") != null);
}

test "a changed menu with a comment in it is not written" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var source = try example(a, "hello/hello.form.zig");
    var form = source.form;
    const items = [_]Item{.{ .text = "File" }};
    form.menu = &items;
    source = try files.update(a, &source, &form);
    const commented = try common.replace(a, source.texts[0], ".{ .text = \"File\" },", ".{ .text = \"File\" }, // the one menu");
    var diagnostic: read.Diagnostic = .{};
    source = try read.read(a, .zig, .{ commented, "" }, &diagnostic);
    // the rest of the form is still written
    form = source.form;
    form.title = "Hi";
    _ = try files.update(a, &source, &form);
    form.menu = &.{.{ .text = "Edit" }};
    try testing.expectError(error.CommentInMenu, files.update(a, &source, &form));
}

test "what is wrong with a menu" {
    const cases = [_]struct { items: []const Item, fault: Form.menus.Fault }{
        .{ .items = &.{.{ .depth = 1, .text = "A" }}, .fault = .too_deep },
        .{ .items = &.{ .{ .text = "A" }, .{ .depth = 2, .text = "B" } }, .fault = .too_deep },
        .{ .items = &.{.{ .separator = true, .text = "A" }}, .fault = .separator_content },
        .{ .items = &.{ .{ .separator = true }, .{ .depth = 1, .text = "B" } }, .fault = .separator_content },
        .{ .items = &.{ .{ .text = "A", .click = "a" }, .{ .depth = 1, .text = "B" } }, .fault = .submenu_click },
        .{ .items = &.{.{ .text = "Open", .letter = 'x' }}, .fault = .bad_letter },
        .{ .items = &.{.{ .text = "Open", .letter = '&' }}, .fault = .bad_letter },
        .{ .items = &.{.{ .separator = true, .shortcut = .{ .key = .a } }}, .fault = .separator_content },
        .{ .items = &.{ .{ .text = "A", .shortcut = .{ .key = .a } }, .{ .depth = 1, .text = "B" } }, .fault = .submenu_click },
        .{ .items = &.{.{ .text = "A", .shortcut = .{ .ctrl = true } }}, .fault = .bad_shortcut },
        .{ .items = &.{ .{ .text = "A", .shortcut = .{ .key = .a, .ctrl = true } }, .{ .text = "B", .shortcut = .{ .key = .a, .ctrl = true } } }, .fault = .duplicate_shortcut },
    };
    for (cases) |case| {
        const found = Form.menus.problem(case.items) orelse return error.TestExpectedProblem;
        try testing.expectEqual(case.fault, found.fault);
    }
    try testing.expectEqual(null, Form.menus.problem(&.{ .{ .text = "Open", .letter = 'o' }, .{ .depth = 1, .text = "B" } }));
    // the same key with other modifiers is another shortcut
    try testing.expectEqual(null, Form.menus.problem(&.{ .{ .text = "A", .shortcut = .{ .key = .a, .ctrl = true } }, .{ .text = "B", .shortcut = .{ .key = .a, .alt = true } } }));
    // a handler's name is checked with the form's
    const form: Form = .{ .menu = &.{.{ .text = "A", .click = "not a name" }} };
    try testing.expectEqualStrings("not a name", (form.problem() orelse return error.TestExpectedProblem).bad_name);
}

test "a menu the reader cannot read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head =
        \\const riptide_form = @import("riptide_form.zig");
        \\const handlers = @import("h.zig");
        \\pub const Control = enum {};
        \\pub const form: riptide_form.Form = .{
        \\    .controls = &.{},
        \\
    ;
    const bad = [_][2][]const u8{
        .{ "    .menu = &.{ .{ .text = \"A\", .letter = \"A\" } },\n", "a letter is a letter or digit" },
        .{ "    .menu = &.{ .{ .text = \"A\", .kind = .label } },\n", "a menu item has no field \"kind\"" },
        .{ "    .menu = &.{ .{ .text = \"A\", .items = &.{} } },\n", "a submenu has no items" },
        .{ "    .menu = &.{ .{ .text = \"A\", .letter = 'B' } },\n", "has a letter that is not" },
        .{ "    .menu = .{ .{ .text = \"A\" } },\n", "a menu is &.{ items }" },
        .{ "    .menu = &.{ .{ .text = \"A\" } },\n    .menu_count = 1,\n", "Zig's menu has no field \"menu_count\"" },
        .{ "    .menu = &.{ .{ .text = \"A\", .shortcut = .{ .key = .ctrl } } },\n", "no key is named .ctrl" },
        .{ "    .menu = &.{ .{ .text = \"A\", .shortcut = .{ .key = .a, .text = \"A\" } } },\n", "a shortcut has no field \"text\"" },
        .{ "    .menu = &.{ .{ .text = \"A\", .shortcut = \"Ctrl+A\" } },\n", "a shortcut is a struct literal" },
        .{ "    .menu = &.{ .{ .text = \"A\", .shortcut = .{ .shift = true } } },\n", "has a shortcut with no key" },
    };
    for (bad) |case| {
        const body = try std.mem.concat(a, u8, &.{ head, case[0], "};\n" });
        var diagnostic: read.Diagnostic = .{};
        try testing.expectError(error.Unreadable, read.read(a, .zig, .{ body, "" }, &diagnostic));
        if (std.mem.find(u8, diagnostic.message, case[1]) == null) {
            std.log.err("\"{s}\" does not say \"{s}\"", .{ diagnostic.message, case[1] });
            return error.TestUnexpectedResult;
        }
    }
}

test "C's menu counts its items" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = try example(a, "hello/hello.form.c");
    var form = source.form;
    form.menu = &.{ .{ .text = "File" }, .{ .depth = 1, .text = "Close", .click = "hello_close" } };
    const done = try files.update(a, &source, &form);
    const wrong = try common.replace(a, done.texts[0], ".count = 1 }", ".count = 2 }");
    var diagnostic: read.Diagnostic = .{};
    try testing.expectError(error.Unreadable, read.read(a, .c, .{ wrong, done.texts[1] }, &diagnostic));
    try testing.expect(std.mem.find(u8, diagnostic.message, "the menu's count of its items is 1: .count = 1") != null);
    const uncounted = try common.replace(a, done.texts[0], "    .menu_count = 1,\n", "");
    try testing.expectError(error.Unreadable, read.read(a, .c, .{ uncounted, done.texts[1] }, &diagnostic));
    try testing.expect(std.mem.find(u8, diagnostic.message, ".menu_count = 1") != null);
}

test "C reads a shortcut's key by its name in the standard files" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = try example(a, "hello/hello.form.c");
    var form = source.form;
    form.menu = &.{ .{ .text = "File" }, .{ .depth = 1, .text = "Close", .shortcut = .{ .key = .d0, .alt = true }, .click = "hello_close" } };
    const done = try files.update(a, &source, &form);
    try testing.expect(std.mem.find(u8, done.texts[0], ".shortcut = { .key = RIPTIDE_KEY_D0, .alt = true }") != null);
    const wrong = try common.replace(a, done.texts[0], "RIPTIDE_KEY_D0", "RIPTIDE_KEY_ZERO");
    var diagnostic: read.Diagnostic = .{};
    try testing.expectError(error.Unreadable, read.read(a, .c, .{ wrong, done.texts[1] }, &diagnostic));
    try testing.expect(std.mem.find(u8, diagnostic.message, "no key is named RIPTIDE_KEY_ZERO") != null);
}
