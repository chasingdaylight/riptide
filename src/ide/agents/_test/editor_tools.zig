//! Tests: the editor's tools on RIPTIDE's MCP server, answered from a
//! frame: the open files, the selections with their columns in characters
//! (a file ignored or excluded giving no text), the Problems view's
//! entries, and the project.

const std = @import("std");
const rstd = @import("rstd");
const frame_test = @import("../../_test/frame.zig");
const file_edits = @import("../../file_edits.zig");
const tools = @import("../tools.zig");
const Frame = @import("../../Frame.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;
const Value = std.json.Value;
const Problem = @import("../../problems.zig").Problem;

/// The tool `name`'s answer, read as JSON.
fn call(f: *Fixture, a: Allocator, name: []const u8, args: ?[]const u8) !Value {
    const arguments: ?Value = if (args) |text| try std.json.parseFromSliceLeaky(Value, a, text, .{}) else null;
    const ans = try tools.answer(&f.frame, a, .{ .id = .{ .number = 1 }, .name = name, .arguments = arguments });
    if (ans.is_error) return error.ToolFailed;
    return std.json.parseFromSliceLeaky(Value, a, ans.text, .{});
}

fn get(v: Value, name: []const u8) !Value {
    return rstd.mcp.Server.field(v, name) orelse error.Missing;
}

test "ide agent editor tools: the open files, and the focused one's selections in characters" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.openSamples();
    _ = try f.frame.documents.adopt("u.zig", try testing.allocator.dupe(u8, "// é and ü\nconst x = 1;\n"));
    try f.frame.openFile("u.zig");
    try f.step();

    const files = (try get(try call(&f, a, "get_open_files", null), "files")).array.items;
    try testing.expectEqual(@as(usize, 3), files.len);
    try testing.expectEqualStrings("hello.zig", (try get(files[0], "path")).string);
    try testing.expectEqualStrings("zig", (try get(files[0], "language")).string);
    try testing.expectEqualStrings("c", (try get(files[1], "language")).string);
    try testing.expectEqualStrings("text", (try get(files[2], "view")).string);
    try testing.expect(!(try get(files[0], "unsaved")).bool);
    try testing.expect((try get(files[2], "focused")).bool);
    try testing.expect(!(try get(files[0], "focused")).bool);

    // from after "é" to the second line's "x", and a cursor, kept in order of place
    const doc = f.frame.documents.find("u.zig") orelse return error.TestUnexpectedResult;
    try doc.buf.setSelections(&.{ .{ .cursor = 18, .mark = 5 }, .at(0) }, 0);
    const sel = try call(&f, a, "get_selection", null);
    try testing.expectEqualStrings("u.zig", (try get(sel, "path")).string);
    const ranges = (try get(sel, "selections")).array.items;
    try testing.expectEqual(@as(usize, 2), ranges.len);
    try testing.expectEqual(@as(i64, 1), (try get(try get(ranges[1], "start"), "line")).integer);
    // "// é" is four characters, five bytes
    try testing.expectEqual(@as(i64, 5), (try get(try get(ranges[1], "start"), "column")).integer);
    try testing.expectEqual(@as(i64, 2), (try get(try get(ranges[1], "end"), "line")).integer);
    try testing.expectEqual(@as(i64, 6), (try get(try get(ranges[1], "end"), "column")).integer);
    try testing.expectEqualStrings(" and ü\nconst", (try get(ranges[1], "text")).string);
    try testing.expectEqualStrings("", (try get(ranges[0], "text")).string);

    // a change not saved
    var edit = [_]rstd.text.Replacement{.{ .range = .{ .min = 0, .max = 0 }, .text = "x" }};
    try testing.expect(try file_edits.apply(doc, &edit));
    const again = (try get(try call(&f, a, "get_open_files", null), "files")).array.items;
    try testing.expect((try get(again[2], "unsaved")).bool);
}

test "ide agent editor tools: no project and no text tab, problems by file, an argument of the wrong type" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    try testing.expect((try get(try call(&f, a, "get_selection", null), "path")) == .null);
    try testing.expect((try get(try call(&f, a, "get_project", null), "folder")) == .null);
    try testing.expectEqual(@as(usize, 0), (try get(try call(&f, a, "get_diagnostics", null), "diagnostics")).array.items.len);
    try testing.expectError(error.ToolFailed, call(&f, a, "get_diagnostics", "{\"path\":3}"));
    try testing.expectError(error.ToolFailed, call(&f, a, "no_such_tool", null));
}

test "ide agent editor tools: a project's folder and steps; an ignored file's selection without its text" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = ".gitignore", .data = "secret.zig\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "secret.zig", .data = "const key = 1;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "open.zig", .data = "const x = 1;\n" });
    try tmp.dir.createDirPath(io, "zig-out");
    try tmp.dir.writeFile(io, .{ .sub_path = "zig-out/gen.zig", .data = "const y = 2;\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const proj = try call(&f, a, "get_project", null);
    const folder = (try get(proj, "folder")).string;
    try testing.expect(std.Io.Dir.path.isAbsolute(folder) and std.mem.endsWith(u8, folder, &tmp.sub_path));

    for ([_][]const u8{ "secret.zig", "zig-out/gen.zig", "open.zig" }, [_]bool{ true, true, false }) |name, excluded| {
        const p = try std.Io.Dir.path.join(a, &.{ folder, name });
        try f.frame.queue.push("open", .{ .string = p });
        for (0..2) |_| try f.step();
        const doc = f.frame.documents.find(p) orelse return error.TestUnexpectedResult;
        try doc.buf.setSelections(&.{.{ .cursor = 0, .mark = 5 }}, 0);
        const sel = try call(&f, a, "get_selection", null);
        try testing.expectEqualStrings(p, (try get(sel, "path")).string);
        try testing.expectEqual(excluded, (try get(sel, "excluded")).bool);
        const text = try get((try get(sel, "selections")).array.items[0], "text");
        if (excluded) try testing.expect(text == .null) else try testing.expectEqualStrings("const", text.string);
    }
}

test "ide agent editor tools: the Problems view's entries, for one file or all" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const found = [_]Problem{
        .{ .path = "C:\\p\\a.zig", .line = 3, .column = 5, .severity = .@"error", .message = "unused local", .source = "ast" },
        .{ .path = "C:\\p\\b.zig", .line = 1, .severity = .warning, .message = "shadowed" },
    };
    try f.frame.analysis.results.append(testing.allocator, .{ .arena = .init(testing.allocator), .kind = .ast, .path = "C:\\p\\a.zig", .version = 1, .problems = &found });
    f.frame.analysis.version += 1;
    const all = (try get(try call(&f, a, "get_diagnostics", null), "diagnostics")).array.items;
    try testing.expectEqual(@as(usize, 2), all.len);
    const one = (try get(try call(&f, a, "get_diagnostics", "{\"path\":\"c:/p/a.zig\"}"), "diagnostics")).array.items;
    try testing.expectEqual(@as(usize, 1), one.len);
    try testing.expectEqual(@as(i64, 3), (try get(one[0], "line")).integer);
    try testing.expectEqual(@as(i64, 5), (try get(one[0], "column")).integer);
    try testing.expectEqualStrings("error", (try get(one[0], "severity")).string);
    try testing.expectEqualStrings("unused local", (try get(one[0], "message")).string);
    try testing.expectEqualStrings("ast", (try get(one[0], "source")).string);
}
