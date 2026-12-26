//! Tests: what refers to a document's text (the problems of a build and of
//! the analysis, the breakpoints and the lines a program was built from),
//! written as text and put in a new frame: it is on the same text there,
//! and moves with it as before.

const std = @import("std");
const analysis = @import("../../analysis.zig");
const expectFields = @import("fields.zig").expect;
const frame_test = @import("../../_test/frame.zig");
const margins = @import("../../debugger/margins.zig");
const problem_texts = @import("../../problem_texts.zig");
const project_form = @import("../project.zig");
const project_mod = @import("../../../project/__root__.zig");
const text_lines = @import("../../debugger/text_lines.zig");
const Frame = @import("../../Frame.zig");
const Places = @import("../places.zig");
const saved_texts = @import("../texts.zig");
const written = @import("../written.zig");

const testing = std.testing;
const gpa = testing.allocator;
const io = testing.io;

const source = "int main(void) {\n  int x = 1;\n  x += 2;\n  return x;\n}\n";

const Written = struct { documents: [:0]const u8, project: [:0]const u8, places: [:0]const u8, path: []const u8 };

fn write(arena: std.mem.Allocator, fr: *const Frame, path: []const u8) !Written {
    return .{
        .documents = try written.write(arena, try saved_texts.takeDocuments(arena, &fr.documents)),
        .project = try written.write(arena, try project_form.take(arena, &fr.projects) orelse return error.TestUnexpectedResult),
        .places = try written.write(arena, try Places.take(arena, fr)),
        .path = try arena.dupe(u8, path),
    };
}

fn make(arena: std.mem.Allocator, w: Written, fr: *Frame) !void {
    fr.io = io;
    const docs = try written.read(saved_texts.Documents, arena, w.documents);
    try testing.expectEqual(@as(usize, 0), (try saved_texts.makeDocuments(arena, &docs, &fr.documents)).len);
    const p = try written.read(project_form.Project, arena, w.project);
    try project_form.make(&p, io, &fr.projects);
    try (try written.read(Places, arena, w.places)).put(fr);
}

/// A frame whose file has two lines typed above a breakpoint on its line 3,
/// after a build and a check of it.
fn old(arena: std.mem.Allocator, tmp: *testing.TmpDir) !Written {
    try tmp.dir.writeFile(io, .{ .sub_path = "main.c", .data = source });
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    const fr = &f.frame;
    fr.io = io;
    try fr.queue.push("open_project", .{ .string = try arena.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    const p = try fr.projects.get(io);
    const path = try p.pathOf(arena, "main.c");
    _ = try p.toggleBreakpoint(io, path, 3, 1);
    try fr.queue.push("open", .{ .string = path });
    for (0..2) |_| try f.step();
    const d = fr.documents.find(path) orelse return error.TestUnexpectedResult;
    _ = try margins.marks(fr, arena, path);
    try fr.problem_list.build_texts.addOpen(gpa, fr);
    try fr.debugger.lines.built.addOpen(gpa, fr);
    {
        var result: std.heap.ArenaAllocator = .init(gpa);
        errdefer result.deinit();
        const own_path = try result.allocator().dupe(u8, path);
        const found = try result.allocator().dupe(project_mod.problems.Problem, &.{.{ .path = path, .line = 3, .column = 3, .severity = .warning, .message = "x", .source = "zig" }});
        var texts: problem_texts.Texts = .{};
        try texts.addOpen(gpa, fr);
        try fr.analysis.results.append(gpa, .{ .arena = result, .kind = .tidy, .path = own_path, .version = d.buf.version, .problems = found, .texts = texts });
    }
    try fr.analysis.tidy_wanted.append(gpa, try gpa.dupe(u8, path));
    try fr.analysis.seen.append(gpa, .{ .path = try gpa.dupe(u8, path), .version = d.buf.version, .saves = d.saves, .changed_us = 5 });
    // a text of a document that is closed is of no use
    try fr.problem_list.build_texts.list.append(gpa, .{ .id = 99, .path = try gpa.dupe(u8, "gone.c"), .text = try d.opened.dupe(gpa) });
    try d.buf.replace(.{ .min = 0, .max = 0 }, "// one\n// two\n");
    d.buf.closeStep();
    try testing.expectEqual(4, (try margins.marks(fr, arena, path))[0].line);
    return write(arena, fr, path);
}

test "ide saved places: breakpoints, problems and built lines are on their text in a new frame" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const w = try old(arena, &tmp);

    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    const fr = &f.frame;
    try make(arena, w, fr);
    try testing.expectEqualStrings(w.places, (try write(arena, fr, w.path)).places);
    try testing.expectEqual(@as(usize, 1), fr.problem_list.build_texts.list.items.len);

    // the breakpoint is where it was, and goes back with its text
    try testing.expectEqual(4, (try margins.marks(fr, arena, w.path))[0].line);
    const d = fr.documents.find(w.path) orelse return error.TestUnexpectedResult;
    try testing.expect(try d.buf.undo());
    try testing.expectEqual(2, (try margins.marks(fr, arena, w.path))[0].line);
    // the check's text is the file's before the lines typed
    const r = &fr.analysis.results.items[0];
    try testing.expectEqualStrings("x", r.problems[0].message);
    try testing.expectEqual(@as(u64, source.len), r.texts.list.items[0].text.len);
}

test "ide saved places: pieces that are not there are an error, and the frame ends well" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const w = try old(arena, &tmp);
    var bad = try written.read(Places, arena, w.places);
    bad.lines.anchors = &.{.{ .id = 1, .doc = bad.lines.anchors[0].doc, .pieces = &.{.{ .len = 1 << 20 }} }};
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const docs = try written.read(saved_texts.Documents, arena, w.documents);
    _ = try saved_texts.makeDocuments(arena, &docs, &f.frame.documents);
    try testing.expectError(error.BadSaved, bad.put(&f.frame));
}

test "ide saved places: every field is written or begun again" {
    const Texts = std.meta.Child(@FieldType(@FieldType(problem_texts.Texts, "list"), "items"));
    try expectFields(Texts, &.{ "id", "path", "text" }, &.{});
    // a check that runs is run again
    try expectFields(analysis.Analysis, &.{ "root", "results", "seen", "build_wanted", "tidy_wanted", "told" }, &.{ "gpa", "jobs", "version", "redraw_in_us", "on", "tidy_name", "tidy_missing", "tidy_packaged" });
    try expectFields(std.meta.Child(@FieldType(@FieldType(analysis.Analysis, "results"), "items")), &.{ "arena", "kind", "path", "version", "problems", "texts" }, &.{});
    try expectFields(std.meta.Child(@FieldType(@FieldType(analysis.Analysis, "seen"), "items")), &.{ "path", "version", "saves" }, &.{"changed_us"});
    try expectFields(text_lines.Lines, &.{ "anchors", "made", "built", "for_build" }, &.{ "gpa", "key", "now" });
    try expectFields(std.meta.Child(@FieldType(@FieldType(text_lines.Lines, "anchors"), "items")), &.{ "id", "doc", "text", "offset", "saves" }, &.{"used"});
    // what is not here is in the settings' text
    try expectFields(project_mod.debugging.Breakpoint, &.{ "line", "file_line", "anchor", "hit_count", "bound", "label", "file", "column", "address", "condition", "enabled", "ignore_hits", "log_message", "address_range_size", "break_on_write", "break_on_read", "break_on_execute", "module", "module_unload" }, &.{"elsewhere"});
}
