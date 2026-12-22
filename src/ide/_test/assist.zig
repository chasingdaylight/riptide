//! Tests: completion, the call helper and hover in a text tab, from the
//! fake language server `zig build test` builds; and its semantic tokens.

const std = @import("std");
const build_options = @import("build_options");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const semantic = @import("../assist/semantic.zig");
const Document = @import("../documents.zig").Document;
const Settings = @import("../../project/Settings.zig");
const ui = @import("../../ui/__root__.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;
const CodeColor = ui.editor.CodeColor;

/// Steps until `cond` holds, for five seconds at most.
fn waitFor(f: *Fixture, comptime cond: fn (*Fixture) bool) !void {
    for (0..500) |_| {
        try f.step();
        if (cond(f)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn running(f: *Fixture) bool {
    const s = f.frame.servers.get(.zig) orelse return false;
    return s.state == .running;
}

fn listOpen(f: *Fixture) bool {
    return f.frame.assist.completion.open;
}

fn helperShown(f: *Fixture) bool {
    return f.frame.assist.call.shown != null and f.frame.assist.call.pending == null;
}

fn hoverShown(f: *Fixture) bool {
    return f.frame.assist.hoverShown();
}

/// Writes the project's settings, naming the fake server for Zig.
fn writeSettings(a: std.mem.Allocator, dir: Io.Dir) !void {
    const io = testing.io;
    const cwd = try std.process.currentPathAlloc(io, a);
    var settings: Settings = .init(testing.allocator);
    defer settings.deinit();
    settings.zig_server = try testing.allocator.dupe(u8, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe }));
    const text = try settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = text });
}

fn textOf(a: std.mem.Allocator, f: *Fixture, path: []const u8) ![]const u8 {
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    return doc.buf.slice(a, .{ .min = 0, .max = doc.buf.len() });
}

test "ide assist: completion as a word is typed, the call helper and hover" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try writeSettings(a, tmp.dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const path = try a.print("{s}/a.zig", .{root});
    try f.frame.openFile(path);
    try waitFor(&f, running);

    // a word begun opens the list; Return puts in the item selected
    try f.typeText("a");
    try waitFor(&f, listOpen);
    try testing.expectEqual(@as(usize, 3), f.frame.assist.completion.items.len);
    try testing.expectEqualStrings("alpha", f.frame.assist.completion.items[0].label);
    try f.h.push(.{ .kind = .press, .key = .@"return" });
    try f.h.push(.{ .kind = .text, .string = "\n" });
    try f.step();
    try f.step();
    try testing.expectEqualStrings("alpha", try textOf(a, &f, path));
    try testing.expect(!f.frame.assist.completion.open);

    // a parenthesis shows the call helper, a comma moves to the next parameter
    try f.typeText("(");
    try waitFor(&f, helperShown);
    const first = f.frame.assist.call.shown orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("alpha(a: u8, b: u8)", first.label);
    try testing.expectEqualStrings("a: u8", first.label[first.active_start..first.active_end]);
    try f.typeText(",");
    for (0..500) |_| {
        try f.step();
        const c = f.frame.assist.call.shown orelse continue;
        if (c.active_start == 13) break;
        try io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    // Escape closes it
    try f.key(.esc, 0);
    try testing.expect(f.frame.assist.call.shown == null);

    // Ctrl+Space asks for the list, and types no space; Escape closes it
    try f.key(.space, m.ctrl);
    try waitFor(&f, listOpen);
    try testing.expectEqualStrings("alpha(,", try textOf(a, &f, path));
    try f.key(.esc, 0);
    try testing.expect(!f.frame.assist.completion.open);

    // the mouse resting on a word shows what the server says of it
    const anchor = f.frame.assist.cursor_anchor orelse return error.TestUnexpectedResult;
    // somewhere over the word, left of the cursor's place
    var x = anchor.x;
    while (x > 0) : (x -= 2) {
        try f.h.moveMouse(x, anchor.y - 4);
        try f.step();
        const w = f.frame.assist.hover.word orelse continue;
        if (w[0] == 0 and w[1] == 5) break;
    } else return error.TestUnexpectedResult;
    f.h.now_us += std.time.us_per_s;
    try waitFor(&f, hoverShown);
    try testing.expectEqualStrings("word alpha", f.frame.assist.hover.text);
    // and leaving the text closes it
    try f.h.moveMouse(-100, -100);
    try f.step();
    try f.step();
    try testing.expect(!f.frame.assist.hoverShown());
}

fn tokensCame(f: *Fixture) bool {
    for (f.frame.assist.semantic.list.items) |e| if (e.pending == null and e.version != std.math.maxInt(u64)) return true;
    return false;
}

/// The color of the byte at `at` of `doc` as the text view colors it.
fn colorAt(a: std.mem.Allocator, f: *Fixture, doc: *Document, at: u64) !?CodeColor {
    const h = (try semantic.highlighter(&f.frame, a, doc)) orelse return null;
    for (try h.spans(h.ctx, a, &doc.buf, .{ .min = 0, .max = doc.buf.len() })) |s| {
        if (s.range.min <= at and at < s.range.max) return s.color;
    }
    return null;
}

test "ide assist: semantic tokens over tree-sitter's colors, moved with the text" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try writeSettings(a, tmp.dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const x: Thing = make(1);\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const path = try a.print("{s}/a.zig", .{root});
    try f.frame.openFile(path);
    try waitFor(&f, running);
    try waitFor(&f, tokensCame);
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    // `Thing` a type and `make` a function, as the server says
    try testing.expectEqual(CodeColor.type, try colorAt(a, &f, doc, 9));
    try testing.expectEqual(CodeColor.symbol, try colorAt(a, &f, doc, 17));
    // a line put before them moves them, before the server answers again
    try doc.buf.replace(.{ .min = 0, .max = 0 }, "// c\n");
    try testing.expectEqual(CodeColor.type, try colorAt(a, &f, doc, 14));
    try testing.expectEqual(CodeColor.symbol, try colorAt(a, &f, doc, 22));
}
