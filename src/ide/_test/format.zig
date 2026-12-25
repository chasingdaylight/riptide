//! Tests: formatting a file, and its selection, through the fake language
//! server `zig build test` builds, each one step of the history; and
//! formatting before a save where the project says.

const std = @import("std");
const fake_project = @import("fake_project.zig");
const frame_test = @import("frame.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const waitFor = fake_project.waitFor;

const source = "fn a() void {\n\tx();  \n\ty();  \n}\n";

fn answered(f: *Fixture) bool {
    return f.frame.assist.format.pending == null;
}

fn saved(f: *Fixture) bool {
    return f.frame.assist.format.pending == null and f.frame.queue.head >= f.frame.queue.items.items.len;
}

test "ide format: the document, a selection, undo, and formatting on save" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const path = try fake_project.open(&f, a, &tmp, "a.zig", source);
    try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;

    // the selection's line alone
    try doc.buf.setSelections(&.{.{ .mark = 15, .cursor = 17 }}, 0);
    try f.frame.queue.push("format_selection", .{ .tab = tab.id });
    try f.step();
    try waitFor(&f, answered);
    try testing.expectEqualStrings("fn a() void {\n    x();\n\ty();  \n}\n", try fake_project.textOf(a, &f, path));
    try testing.expectEqualStrings("Formatted", f.frame.status);

    // the whole text, then undone in one step
    try f.frame.queue.push("format_document", .{ .tab = tab.id });
    try f.step();
    try waitFor(&f, answered);
    try testing.expectEqualStrings("fn a() void {\n    x();\n    y();\n}\n", try fake_project.textOf(a, &f, path));
    try f.frame.queue.push("undo", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqualStrings("fn a() void {\n    x();\n\ty();  \n}\n", try fake_project.textOf(a, &f, path));

    // saved where the project formats on save: the file is formatted
    (try f.frame.projects.get(testing.io)).settings.format_on_save = true;
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    try waitFor(&f, saved);
    try f.step();
    const on_disk = try tmp.dir.readFileAlloc(testing.io, "a.zig", a, .limited(1 << 16));
    try testing.expectEqualStrings("fn a() void {\n    x();\n    y();\n}\n", on_disk);
}
