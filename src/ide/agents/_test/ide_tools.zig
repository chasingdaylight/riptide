//! Tests: the tools of Claude Code's `ide` server answered from a frame, in
//! the shapes of VS Code's extension: the selection with its characters in
//! UTF-16 units, the open editors, the folders, the diagnostics by file,
//! and the diff tools' answers with no diff open.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const calls = @import("call.zig");
const ide_tools = @import("../ide_tools.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Problem = @import("../../problems.zig").Problem;
const get = calls.get;

fn call(f: *Fixture, a: std.mem.Allocator, name: []const u8, args: ?[]const u8) !std.json.Value {
    return calls.callOn(f, a, ide_tools.answer, name, args);
}

fn word(f: *Fixture, a: std.mem.Allocator, name: []const u8, args: ?[]const u8) ![]const u8 {
    const ans = try calls.askOn(f, a, ide_tools.answer, name, args, true, 0) orelse return error.Waits;
    return ans.text;
}

test "ide agent claude tools: no editor, then the selection in UTF-16 units and the open editors" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.step();
    const none = try call(&f, a, "getCurrentSelection", null);
    try testing.expect(!(try get(none, "success")).bool);
    try testing.expectEqualStrings("No active editor found", (try get(none, "message")).string);
    try testing.expect(!(try get(try call(&f, a, "getLatestSelection", null), "success")).bool);
    const folders = try call(&f, a, "getWorkspaceFolders", null);
    try testing.expectEqual(@as(usize, 0), (try get(folders, "folders")).array.items.len);

    // "😀" is two UTF-16 units and four bytes
    _ = try f.frame.documents.adopt("C:\\p\\u.zig", try testing.allocator.dupe(u8, "// \u{1F600}é\nconst x = 1;\n"));
    try f.frame.openFile("C:\\p\\u.zig");
    try f.step();
    const doc = f.frame.documents.find("C:\\p\\u.zig") orelse return error.TestUnexpectedResult;
    try doc.buf.setSelections(&.{.{ .cursor = 15, .mark = 3 }}, 0);
    const sel = try call(&f, a, "getCurrentSelection", null);
    try testing.expect((try get(sel, "success")).bool);
    try testing.expectEqualStrings("C:\\p\\u.zig", (try get(sel, "filePath")).string);
    try testing.expectEqualStrings("file:///C:/p/u.zig", (try get(sel, "fileUrl")).string);
    try testing.expectEqualStrings("\u{1F600}é\nconst", (try get(sel, "text")).string);
    const range = try get(sel, "selection");
    try testing.expectEqual(@as(i64, 0), (try get(try get(range, "start"), "line")).integer);
    try testing.expectEqual(@as(i64, 3), (try get(try get(range, "start"), "character")).integer);
    try testing.expectEqual(@as(i64, 1), (try get(try get(range, "end"), "line")).integer);
    try testing.expectEqual(@as(i64, 5), (try get(try get(range, "end"), "character")).integer);
    try testing.expect(!(try get(range, "isEmpty")).bool);

    const tabs = (try get(try call(&f, a, "getOpenEditors", null), "tabs")).array.items;
    try testing.expectEqual(@as(usize, 1), tabs.len);
    try testing.expectEqualStrings("file:///C:/p/u.zig", (try get(tabs[0], "uri")).string);
    try testing.expectEqualStrings("u.zig", (try get(tabs[0], "label")).string);
    try testing.expectEqualStrings("zig", (try get(tabs[0], "languageId")).string);
    try testing.expect((try get(tabs[0], "isActive")).bool);
    try testing.expect(!(try get(tabs[0], "isDirty")).bool);
}

test "ide agent claude tools: diagnostics by file, for one file or all; the diff tools' words" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const found = [_]Problem{
        .{ .path = "C:\\p\\a.zig", .line = 3, .column = 5, .end_column = 9, .severity = .@"error", .message = "unused local", .source = "ast" },
        .{ .path = "C:\\p\\b.zig", .line = 1, .severity = .warning, .message = "shadowed" },
        .{ .path = "C:\\p\\a.zig", .line = 7, .severity = .note, .message = "declared here" },
    };
    try f.frame.analysis.results.append(testing.allocator, .{ .arena = .init(testing.allocator), .kind = .ast, .path = "C:\\p\\a.zig", .version = 1, .problems = &found, .texts = .{} });
    f.frame.analysis.version += 1;
    const all = (try call(&f, a, "getDiagnostics", null)).array.items;
    try testing.expectEqual(@as(usize, 2), all.len);
    try testing.expectEqualStrings("file://C:\\p\\a.zig", (try get(all[0], "uri")).string);
    const in_a = (try get(all[0], "diagnostics")).array.items;
    try testing.expectEqual(@as(usize, 2), in_a.len);
    try testing.expectEqualStrings("Error", (try get(in_a[0], "severity")).string);
    try testing.expectEqualStrings("unused local", (try get(in_a[0], "message")).string);
    const r = try get(in_a[0], "range");
    try testing.expectEqual(@as(i64, 2), (try get(try get(r, "start"), "line")).integer);
    try testing.expectEqual(@as(i64, 4), (try get(try get(r, "start"), "character")).integer);
    try testing.expectEqual(@as(i64, 8), (try get(try get(r, "end"), "character")).integer);
    try testing.expectEqualStrings("Information", (try get(in_a[1], "severity")).string);

    const one = (try call(&f, a, "getDiagnostics", "{\"uri\":\"file:///c%3A/p/B.zig\"}")).array.items;
    try testing.expectEqual(@as(usize, 1), one.len);
    try testing.expectEqualStrings("Warning", (try get((try get(one[0], "diagnostics")).array.items[0], "severity")).string);
    // Claude Code's own form, the same with slashes, and a path
    for ([_][]const u8{ "file://C:\\\\p\\\\b.zig", "file://C:/p/b.zig", "C:/p/b.zig" }) |uri| {
        const got = (try call(&f, a, "getDiagnostics", try a.print("{{\"uri\":\"{s}\"}}", .{uri}))).array.items;
        try testing.expectEqual(@as(usize, 1), got.len);
        try testing.expectEqualStrings("file://C:\\p\\b.zig", (try get(got[0], "uri")).string);
    }
    try testing.expectError(error.ToolFailed, call(&f, a, "getDiagnostics", "{\"uri\":\"https://x\"}"));
    try testing.expectError(error.ToolFailed, call(&f, a, "getDiagnostics", "{\"uri\":3}"));

    try testing.expectEqualStrings("TAB_CLOSED", try word(&f, a, "close_tab", "{\"tab_name\":\"t\"}"));
    try testing.expectEqualStrings("CLOSED_0_DIFF_TABS", try word(&f, a, "closeAllDiffTabs", null));
    try testing.expectError(error.ToolFailed, call(&f, a, "executeCode", "{\"code\":\"1\"}"));
}
