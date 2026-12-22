//! A changed menu is edited item by item, keeping its comments

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

const testing = std.testing;

const common = @import("common.zig");

const Item = Form.menus.Item;

const zig_menu =
    \\    .menu = &.{
    \\        // the file menu
    \\        .{ .text = "File", .letter = 'F', .items = &.{
    \\            .{ .text = "Open", .shortcut = .{ .key = .o, .ctrl = true }, .click = handlers.greet }, // opens
    \\            // a line
    \\            .{ .separator = true },
    \\            .{ .text = "Close", .click = handlers.close },
    \\        } },
    \\        .{ .text = "Help", .items = &.{ .{ .text = "About", .click = handlers.greet } } }, // one line
    \\    },
    \\
;

/// The Zig example with `zig_menu` for its menu
fn commented(a: std.mem.Allocator) !Source {
    const source = try common.example(a, "hello/hello.form.zig");
    const start = std.mem.find(u8, source.texts[0], "    .menu = &.{\n") orelse return error.TestExpectedFound;
    const end = std.mem.find(u8, source.texts[0], "    .controls = &.{\n") orelse return error.TestExpectedFound;
    const text = try std.mem.concat(a, u8, &.{ source.texts[0][0..start], zig_menu, source.texts[0][end..] });
    var diagnostic: read.Diagnostic = .{};
    return read.read(a, .zig, .{ text, "" }, &diagnostic);
}

/// Expects `form` written into `source` to have `menu` for its menu, and to read back
fn expectMenu(a: std.mem.Allocator, source: *const Source, form: *const Form, menu: []const u8) !void {
    const texts = try write.write(a, source, form);
    if (std.mem.find(u8, texts[0], menu) == null) {
        std.log.err("{s}", .{texts[0]});
        return error.TestExpectedFound;
    }
    _ = try files.update(a, source, form);
}

test "a menu's items changed, added and taken out in place" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = try commented(a);
    const old = source.form.menu;
    try testing.expectEqual(6, old.len);
    var form = source.form;
    // Open renamed and given Shift, a new Save after it, the line gone
    var open = old[1];
    open.text = "Open file";
    open.shortcut.shift = true;
    const items = [_]Item{ old[0], open, .{ .id = 99, .depth = 1, .text = "Save", .click = "close" }, old[3], old[4], old[5] };
    form.menu = &items;
    try expectMenu(a, &source, &form,
        \\    .menu = &.{
        \\        // the file menu
        \\        .{ .text = "File", .letter = 'F', .items = &.{
        \\            .{ .text = "Open file", .shortcut = .{ .key = .o, .ctrl = true, .shift = true }, .click = handlers.greet }, // opens
        \\            .{ .text = "Save", .click = handlers.close },
        \\            .{ .text = "Close", .click = handlers.close },
        \\        } },
        \\        .{ .text = "Help", .items = &.{ .{ .text = "About", .click = handlers.greet } } }, // one line
        \\    },
        \\
    );
    // the shortcut taken out, and Ctrl
    var plain = old[1];
    plain.shortcut = .{};
    form.menu = &[_]Item{ old[0], plain, old[2], old[3], old[4], old[5] };
    try expectMenu(a, &source, &form,
        \\            .{ .text = "Open", .click = handlers.greet }, // opens
        \\
    );
    var shifted = old[1];
    shifted.shortcut = .{ .key = .p, .shift = true };
    form.menu = &[_]Item{ old[0], shifted, old[2], old[3], old[4], old[5] };
    try expectMenu(a, &source, &form,
        \\            .{ .text = "Open", .shortcut = .{ .key = .p, .shift = true }, .click = handlers.greet }, // opens
        \\
    );
}

test "a menu's items moved between submenus keep their comments" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = try commented(a);
    const old = source.form.menu;
    var form = source.form;
    // About into File, at its end; Close out to the bar; Help left with no submenu
    var about = old[5];
    about.depth = 1;
    var close = old[3];
    close.depth = 0;
    form.menu = &[_]Item{ old[0], old[1], old[2], about, close, old[4] };
    try expectMenu(a, &source, &form,
        \\    .menu = &.{
        \\        // the file menu
        \\        .{ .text = "File", .letter = 'F', .items = &.{
        \\            .{ .text = "Open", .shortcut = .{ .key = .o, .ctrl = true }, .click = handlers.greet }, // opens
        \\            // a line
        \\            .{ .separator = true },
        \\            .{ .text = "About", .click = handlers.greet },
        \\        } },
        \\        .{ .text = "Close", .click = handlers.close },
        \\        .{ .text = "Help" }, // one line
        \\    },
        \\
    );
    // the line and its comment into a new submenu of Close, with a new item
    var line = old[2];
    line.depth = 2;
    var closer = old[3];
    closer.click = "";
    form.menu = &[_]Item{ old[0], old[1], closer, line, .{ .id = 99, .depth = 2, .text = "Index" }, old[4], old[5] };
    try expectMenu(a, &source, &form,
        \\        .{ .text = "File", .letter = 'F', .items = &.{
        \\            .{ .text = "Open", .shortcut = .{ .key = .o, .ctrl = true }, .click = handlers.greet }, // opens
        \\            .{ .text = "Close", .items = &.{
        \\                // a line
        \\                .{ .separator = true },
        \\                .{ .text = "Index" },
        \\            } },
        \\        } },
        \\
    );
    // into a list on one line, the comment would be lost
    var into_help = old[2];
    into_help.depth = 1;
    form.menu = &[_]Item{ old[0], old[1], old[3], old[4], old[5], into_help };
    try testing.expectError(error.CommentInTheWay, files.update(a, &source, &form));
    // File's items reordered, its comments with them
    form.menu = &[_]Item{ old[0], old[3], old[2], old[1], old[4], old[5] };
    try expectMenu(a, &source, &form,
        \\        .{ .text = "File", .letter = 'F', .items = &.{
        \\            .{ .text = "Close", .click = handlers.close },
        \\            // a line
        \\            .{ .separator = true },
        \\            .{ .text = "Open", .shortcut = .{ .key = .o, .ctrl = true }, .click = handlers.greet }, // opens
        \\        } },
        \\
    );
}

test "a comment between items that share lines keeps their list as it is" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var source = try commented(a);
    const text = try common.replace(a, source.texts[0], ".{ .text = \"About\", .click = handlers.greet } }", ".{ .text = \"About\", .click = handlers.greet }, // and\n        .{ .text = \"Index\" } }");
    var diagnostic: read.Diagnostic = .{};
    source = try read.read(a, .zig, .{ text, "" }, &diagnostic);
    const old = source.form.menu;
    var form = source.form;
    // a change within an item of it is made
    var about = old[5];
    about.text = "About it";
    form.menu = &[_]Item{ old[0], old[1], old[2], old[3], old[4], about, old[6] };
    try expectMenu(a, &source, &form, ".{ .text = \"About it\", .click = handlers.greet }, // and\n        .{ .text = \"Index\" } }");
    // a change of the list is not
    form.menu = &[_]Item{ old[0], old[1], old[2], old[3], old[4], old[6], old[5] };
    try testing.expectError(error.CommentInTheWay, files.update(a, &source, &form));
}

test "C's counts follow its menu's items" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var source = try common.example(a, "hello/hello.form.c");
    const text = try common.replace(a, source.texts[0], "            { .text = L\"Close\"", "            // the last\n            { .text = L\"Close\"");
    var diagnostic: read.Diagnostic = .{};
    source = try read.read(a, .c, .{ text, source.texts[1] }, &diagnostic);
    const old = source.form.menu;
    var form = source.form;
    // Close out to the bar, and a new Help with About
    var close = old[2];
    close.depth = 0;
    close.shortcut = .{};
    form.menu = &[_]Item{ old[0], old[1], close, .{ .id = 98, .text = "Help" }, .{ .id = 99, .depth = 1, .text = "About", .click = "hello_greet" } };
    try expectMenu(a, &source, &form,
        \\    .menu = (const RiptideMenuItem[]){
        \\        { .text = L"File", .letter = 'F', .items = (const RiptideMenuItem[]){
        \\            { .text = L"Clear name", .letter = 'N', .click = hello_ask_clear },
        \\        }, .count = 1 },
        \\        // the last
        \\        { .text = L"Close", .letter = 'C', .click = hello_close },
        \\        { .text = L"Help", .items = (const RiptideMenuItem[]){
        \\            { .text = L"About", .click = hello_greet },
        \\        }, .count = 1 },
        \\    },
        \\    .menu_count = 3,
        \\
    );
}
