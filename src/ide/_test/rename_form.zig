//! Tests: a rename that changes a form's file shown in the designer goes
//! into its text, changes not saved and all, and the designer reads the
//! form again (#225, #146).

const std = @import("std");
const designer_view = @import("../designer_view.zig");
const fake_project = @import("fake_project.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const waitFor = fake_project.waitFor;

const source = "fn greet() void {}\nfn other() void {\n    greet();\n}\n";

const form =
    \\const riptide_form = @import("riptide_form.zig");
    \\const handlers = @import("a.zig");
    \\
    \\pub const Control = enum { go };
    \\
    \\pub const form: riptide_form.Form = .{
    \\    .title = "T",
    \\    .width = 100,
    \\    .height = 50,
    \\    .controls = &.{
    \\        .{ .kind = .button, .text = "Go", .x = 1, .y = 1, .width = 20, .height = 10, .click = handlers.greet },
    \\    },
    \\};
    \\
;

fn renamed(f: *Fixture) bool {
    return std.mem.startsWith(u8, f.frame.status, "Renamed");
}

test "ide rename: a form's file in the designer takes the edits in its text" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.form.zig", .data = form });
    const path = try fake_project.open(&f, a, &tmp, "a.zig", source);
    const text_tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const form_path = try a.print("{s}/hello.form.zig", .{std.Io.Dir.path.dirname(path) orelse "."});
    try f.frame.openFile(form_path);
    for (0..3) |_| try f.step();
    const design_tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(designer_view.name, design_tab.view);
    const entry = f.frame.designs.find(form_path) orelse return error.TestUnexpectedResult;
    const d = entry.design() orelse return error.TestUnexpectedResult;

    // the form's changes not saved do not keep the rename from its text
    _ = try d.session.add(.button, 40, 10);
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try doc.buf.setSelections(&.{.at(3)}, 0);
    try f.frame.queue.push("rename_symbol", .{ .tab = text_tab.id, .string = "hail" });
    try waitFor(&f, renamed);
    try testing.expectEqualStrings("Renamed in 2 files", f.frame.status);
    try testing.expectEqualStrings("fn hail() void {}\nfn other() void {\n    hail();\n}\n", try fake_project.textOf(a, &f, path));
    const form_text = try fake_project.textOf(a, &f, form_path);
    try testing.expect(std.mem.find(u8, form_text, ".click = handlers.hail }") != null);
    // the designer stays, and reads the form again with the new name and the button added
    try f.step();
    try testing.expectEqualStrings(designer_view.name, design_tab.view);
    try testing.expectEqualStrings("hail", d.session.handler(0, .click));
    try testing.expectEqual(2, d.session.controls.items.len);
    // not saved: the file is as it was
    const on_disk = try tmp.dir.readFileAlloc(io, "hello.form.zig", a, .limited(1 << 16));
    try testing.expectEqualStrings(form, on_disk);
}
