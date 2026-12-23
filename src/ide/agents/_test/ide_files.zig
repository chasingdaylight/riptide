//! Tests: the file tools of Claude Code's `ide` server: a file opened with
//! a range selected, whether one has changes not saved, and a save that
//! asks the user first where it has some (#455).

const std = @import("std");
const rstd = @import("rstd");
const frame_test = @import("../../_test/frame.zig");
const file_edits = @import("../../file_edits.zig");
const calls = @import("call.zig");
const ide_tools = @import("../ide_tools.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;
const get = calls.get;

fn ask(f: *Fixture, a: Allocator, name: []const u8, args: []const u8, serial: u64) !std.json.Value {
    const ans = try calls.askOn(f, a, ide_tools.answer, name, args, true, serial) orelse return error.Waits;
    if (ans.is_error) return error.ToolFailed;
    return std.json.parseFromSliceLeaky(std.json.Value, a, ans.text, .{}) catch {
        // a plain line, as `openFile` answers when it brings the file to the front
        return .{ .string = ans.text };
    };
}

test "ide agent claude files: opened with a range, dirty or not, saved after the user's Yes" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const a = 1;\nfn main() void {\n    a += 1;\n}\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.step();
    const file = try std.Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}/a.zig", .{tmp.sub_path}), a);
    const json_path = try std.json.Stringify.valueAlloc(a, file, .{});

    // not open yet
    const dirty0 = (try ask(&f, a, "checkDocumentDirty", try a.print("{{\"filePath\":{s}}}", .{json_path}), 0));
    try testing.expect(!(try get(dirty0, "success")).bool);

    // opened, "fn main" to the end of "}" selected, in the background
    const opened = (try ask(&f, a, "openFile", try a.print("{{\"filePath\":{s},\"startText\":\"fn main\",\"endText\":\"}}\",\"makeFrontmost\":false}}", .{json_path}), 0));
    try testing.expect((try get(opened, "success")).bool);
    try testing.expectEqual(@as(i64, 5), (try get(opened, "lineCount")).integer);
    try f.step();
    const doc = f.frame.documents.find(file) orelse return error.TestUnexpectedResult;
    const r = doc.buf.primarySelection().range();
    try testing.expectEqual(@as(u64, 13), r.min);
    try testing.expectEqual(@as(u64, 43), r.max);
    // the active editor, without the focus
    const active = f.frame.textTab(f.frame.last_text_tab) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(file, active.expr);
    // to the line's end, and to the front
    const front = (try ask(&f, a, "openFile", try a.print("{{\"filePath\":{s},\"startText\":\"a +=\",\"selectToEndOfLine\":true}}", .{json_path}), 0));
    try testing.expect(std.mem.startsWith(u8, front.string, "Opened file: "));
    try testing.expectEqualStrings("a += 1;", try doc.buf.slice(a, doc.buf.primarySelection().range()));
    try testing.expectError(error.ToolFailed, ask(&f, a, "openFile", "{\"filePath\":\"C:\\\\nowhere\\\\x.zig\"}", 0));

    // nothing to save, then a change: asked, No, then Yes
    const clean = (try ask(&f, a, "saveDocument", try a.print("{{\"filePath\":{s}}}", .{json_path}), 1));
    try testing.expect(!(try get(clean, "saved")).bool);
    var edit = [_]rstd.text.Replacement{.{ .range = .{ .min = 0, .max = 5 }, .text = "var" }};
    try testing.expect(try file_edits.apply(doc, &edit));
    try testing.expect((try get((try ask(&f, a, "checkDocumentDirty", try a.print("{{\"filePath\":{s}}}", .{json_path}), 0)), "isDirty")).bool);
    const save_args = try a.print("{{\"filePath\":{s}}}", .{json_path});
    try testing.expectError(error.Asks, ask(&f, a, "saveDocument", save_args, 2));
    const q = f.frame.claude_ide.core.asked() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("Let the agent save a.zig?", q.title);
    f.frame.claude_ide.core.answerAsked(false);
    const no = (try ask(&f, a, "saveDocument", save_args, 2));
    try testing.expect(!(try get(no, "saved")).bool);
    try testing.expectEqualStrings("The user said No in RIPTIDE.", (try get(no, "message")).string);
    try testing.expect(doc.buf.isModified());

    try testing.expectError(error.Asks, ask(&f, a, "saveDocument", save_args, 3));
    f.frame.claude_ide.core.answerAsked(true);
    const yes = (try ask(&f, a, "saveDocument", save_args, 3));
    try testing.expect((try get(yes, "saved")).bool);
    try testing.expect(!doc.buf.isModified());
    const written = try tmp.dir.readFileAlloc(io, "a.zig", a, .limited(1 << 10));
    try testing.expect(std.mem.startsWith(u8, written, "var a = 1;"));
}
