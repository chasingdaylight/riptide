//! Tests: the parts of a project read from text: the build's steps, the
//! compilation database, the settings.

const std = @import("std");
const CompileCommands = @import("../CompileCommands.zig");
const Settings = @import("../Settings.zig");
const steps = @import("../steps.zig");
const whitespace = @import("rstd").text.whitespace;

const testing = std.testing;

test "project steps: zig build -l read, the default marked" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const out =
        "  install (default)            Copy build artifacts to prefix path\r\n" ++
        "  uninstall                    Remove build artifacts from prefix path\n" ++
        "  a-very-long-step-name-indeed-more-than-28 Its description\n" ++
        "  bare\n" ++
        "warning: something else\n";
    const list = try steps.parse(arena.allocator(), out);
    try testing.expectEqual(@as(usize, 4), list.len);
    try testing.expectEqualStrings("install", list[0].name);
    try testing.expect(list[0].default);
    try testing.expectEqualStrings("Copy build artifacts to prefix path", list[0].description);
    try testing.expect(!list[1].default);
    try testing.expectEqualStrings("a-very-long-step-name-indeed-more-than-28", list[2].name);
    try testing.expectEqualStrings("Its description", list[2].description);
    try testing.expectEqualStrings("bare", list[3].name);
    try testing.expectEqualStrings("", list[3].description);
}

test "project compile commands: arguments and commands, flags made absolute" {
    const json =
        \\[
        \\  { "directory": "C:/p", "file": "src/a.c", "arguments": ["zig", "cc", "-Iinc", "-I", "C:/abs", "-DX=1", "-D", "Y", "-std=c11", "-target", "x86_64-windows-gnu", "-c", "src/a.c"] },
        \\  { "directory": "C:/p", "file": "C:/p/src/b.c", "command": "clang \"-IC:/with space\" -isystem sys -DQ=\\\"s\\\" -c src/b.c" },
        \\  { "file": "skipped.c" }
        \\]
    ;
    var db = try CompileCommands.parse(testing.allocator, json);
    defer db.deinit();
    try testing.expectEqual(@as(usize, 2), db.entries.len);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const e = try db.find(a, "c:\\p\\src\\a.c") orelse return error.TestUnexpectedResult;
    const f = try CompileCommands.flags(a, e);
    try testing.expectEqual(@as(usize, 2), f.include_paths.len);
    try testing.expectEqualStrings("C:\\p\\inc", f.include_paths[0]);
    try testing.expectEqualStrings("C:\\abs", f.include_paths[1]);
    try testing.expectEqualStrings("X=1", f.defines[0]);
    try testing.expectEqualStrings("Y", f.defines[1]);
    try testing.expectEqualStrings("c11", f.standard);
    try testing.expectEqualStrings("x86_64-windows-gnu", f.target);

    const b = try db.find(a, "C:/p/src/b.c") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("clang", b.args[0]);
    const g = try CompileCommands.flags(a, b);
    try testing.expectEqualStrings("C:\\with space", g.include_paths[0]);
    try testing.expectEqualStrings("C:\\p\\sys", g.include_paths[1]);
    try testing.expectEqualStrings("Q=\"s\"", g.defines[0]);

    try testing.expectError(error.NotADatabase, CompileCommands.parse(testing.allocator, "{}"));
}

test "project settings: written, read back, defaults where the file says nothing" {
    var s: Settings = .init(testing.allocator);
    defer s.deinit();
    try testing.expectEqualStrings("run", s.runStep());
    s.form_language = .c;
    s.zig = try testing.allocator.dupe(u8, "C:\\zig\\zig.exe");
    s.run_step = try testing.allocator.dupe(u8, "demo");
    s.indentation = .{ .tabs = true };
    s.tab_width = 8;
    s.trim_trailing_whitespace = false;
    const text = try s.write(testing.allocator);
    defer testing.allocator.free(text);
    var back = try Settings.read(testing.allocator, text);
    defer back.deinit();
    try testing.expectEqual(Settings.Language.c, back.form_language);
    try testing.expectEqualStrings("C:\\zig\\zig.exe", back.zig);
    try testing.expectEqualStrings("", back.build_step);
    try testing.expectEqualStrings("demo", back.runStep());
    try testing.expectEqual(@as(?whitespace.Indent, .{ .tabs = true }), back.indentation);
    try testing.expectEqual(@as(u8, 8), back.tab_width);
    try testing.expect(!back.trim_trailing_whitespace);

    var none = try Settings.read(testing.allocator, "form_language: cobol\nother: 1\nindentation: 5\ntab_width: 99\n");
    defer none.deinit();
    try testing.expectEqual(Settings.Language.zig, none.form_language);
    try testing.expectEqual(@as(?whitespace.Indent, null), none.indentation);
    try testing.expectEqual(@as(u8, 32), none.tab_width);
    try testing.expect(none.trim_trailing_whitespace);
    try testing.expectEqual(@as(?whitespace.Indent, .{ .width = 3 }), Settings.parseIndent("3"));
    try testing.expectEqualStrings("8", Settings.indentName(.{ .width = 8 }));
}

test "project compile commands: a command line joined, and split back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const args = [_][]const u8{ "clang", "-DQ=\"s\"", "-IC:\\with space", "", "-c" };
    const line = try CompileCommands.join(a, &args);
    try testing.expectEqualStrings("clang \"-DQ=\\\"s\\\"\" \"-IC:\\with space\" \"\" -c", line);
    const back = try CompileCommands.split(a, line);
    try testing.expectEqual(args.len, back.len);
    for (args, back) |x, y| try testing.expectEqualStrings(x, y);
}
