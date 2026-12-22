//! Tests: from a control in the designer to its event's handler: the name
//! given, the function found in Zig and in C, and the stub written in the
//! form's file of handlers, made if it is not there, once.

const std = @import("std");
const event_handlers = @import("../event_handlers.zig");
const frame_test = @import("frame.zig");
const text_view = @import("../text_view.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide event handlers: names in Zig and in C" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("closeClick", try event_handlers.nameFor(a, .zig, "hello", "", "close", "click", 0));
    try testing.expectEqualStrings("listDoubleClick2", try event_handlers.nameFor(a, .zig, "hello", "", "list", "double_click", 1));
    try testing.expectEqualStrings("formLoad", try event_handlers.nameFor(a, .zig, "hello", "", "", "load", 0));
    try testing.expectEqualStrings("hello_button1_click", try event_handlers.nameFor(a, .c, "hello", "HELLO_", "HELLO_BUTTON1", "click", 0));
    try testing.expectEqualStrings("hello_load", try event_handlers.nameFor(a, .c, "hello", "HELLO_", "", "load", 0));
}

test "ide event handlers: a definition found, not a call or a declaration" {
    const zig =
        \\const x = closeClick(form);
        \\pub fn closeClick(form: *riptide_form.Instance) void {
    ;
    try testing.expectEqual(@as(?usize, 35), event_handlers.findDefinition(.zig, zig, "closeClick"));
    try testing.expectEqual(@as(?usize, null), event_handlers.findDefinition(.zig, zig, "close"));
    const c =
        \\void hello_close(RiptideForm *form);
        \\static void other(RiptideForm *form) {
        \\    hello_close(form);
        \\}
        \\void
        \\hello_close(RiptideForm *form)
        \\{
    ;
    const at = event_handlers.findDefinition(.c, c, "hello_close") orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.startsWith(u8, c[at..], "hello_close(RiptideForm *form)\n{"));
}

test "ide event handlers: a stub after the standard file's import, and in a new file" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const own = "//! Mine.\n";
    const add = try event_handlers.addition(a, .zig, own, "hello", .{ .name = "nameKeyDown", .signature = .key });
    const whole = try std.mem.concat(a, u8, &.{ own, add.text });
    try testing.expectEqualStrings(
        \\//! Mine.
        \\
        \\const riptide_form = @import("riptide_form.zig");
        \\
        \\pub fn nameKeyDown(form: *riptide_form.Instance, key: u16) bool {
        \\    _ = form;
        \\    _ = key;
        \\    return false;
        \\}
        \\
    , whole);
    try testing.expect(std.mem.startsWith(u8, whole[add.body..], "    _ = form;"));
    const new = try event_handlers.addition(a, .c, "", "hello", .{ .name = "hello_closing", .signature = .close });
    try testing.expectEqualStrings(
        \\// The handlers of the form hello.
        \\#include "hello.form.h"
        \\
        \\bool hello_closing(RiptideForm *form) {
        \\    (void)form;
        \\    return true;
        \\}
        \\
    , new.text);
}

test "ide event handlers: a double click's command names the handler, writes it once, and goes to it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const form_path = try a.print(".zig-cache/tmp/{s}/w.form.zig", .{tmp.sub_path});
    const handlers_path = try a.print(".zig-cache/tmp/{s}/w.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    for (0..2) |_| try f.step();
    try f.frame.queue.push("new_form", .{});
    for (0..3) |_| try f.step();
    const design_tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push("new_form", .{ .tab = design_tab.id, .string = form_path });
    for (0..2) |_| try f.step();
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    _ = try d.session.add(.button, 10, 10);

    // the surface's double click
    d.handler_asked = true;
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings("button1Click", d.session.handler(0, .click));
    const doc = f.frame.documents.find(handlers_path) orelse return error.TestUnexpectedResult;
    const text = try doc.buf.slice(a, .{ .min = 0, .max = doc.buf.len() });
    try testing.expect(std.mem.endsWith(u8, text, "pub fn button1Click(form: *riptide_form.Instance) void {\n    _ = form;\n}\n"));
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(text_view.name, tab.view);
    try testing.expectEqualStrings(handlers_path, tab.expr);
    // the cursor at the end of the body's line
    const body = std.mem.find(u8, text, "_ = form;") orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, body + 9), doc.buf.primarySelection().cursor);

    // again: the function is there, and gone to
    try f.frame.queue.push("goto_event_handler", .{ .tab = design_tab.id });
    for (0..2) |_| try f.step();
    try testing.expectEqual(text.len, doc.buf.len());
    const name = std.mem.find(u8, text, "button1Click") orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, name), doc.buf.primarySelection().cursor);
}

test "ide event handlers: C's handler found in another of the project's files" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "main.c", .data = "#include \"v.form.h\"\n\nvoid v_button1_click(RiptideForm *form) {\n}\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = root });
    for (0..2) |_| try f.step();
    try f.frame.queue.push("new_form", .{});
    for (0..3) |_| try f.step();
    const design_tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push("new_form", .{ .tab = design_tab.id, .string = try a.print("{s}/v.form.c", .{root}) });
    for (0..2) |_| try f.step();
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    _ = try d.session.add(.button, 10, 10);

    try f.frame.queue.push("goto_event_handler", .{ .tab = design_tab.id });
    for (0..3) |_| try f.step();
    try testing.expectEqualStrings("v_button1_click", d.session.handler(0, .click));
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, tab.expr, "main.c"));
    const doc = f.frame.documents.find(tab.expr) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 26), doc.buf.primarySelection().cursor);
    // no file of handlers was made
    try testing.expect(f.frame.documents.find(try a.print("{s}/v.c", .{root})) == null);
}
