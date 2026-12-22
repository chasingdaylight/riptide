//! Tests: the problems read from compilers' output lines.

const std = @import("std");
const problems = @import("../problems.zig");

const testing = std.testing;

fn expectProblem(line: []const u8, path: []const u8, l: u32, c: u32, severity: problems.Severity, message: []const u8) !void {
    const p = problems.parseLine(line) orelse return error.TestExpectedProblem;
    try testing.expectEqualStrings(path, p.path);
    try testing.expectEqual(l, p.line);
    try testing.expectEqual(c, p.column);
    try testing.expectEqual(severity, p.severity);
    try testing.expectEqualStrings(message, p.message);
}

test "problems: Zig's and Clang's lines, with and without drive letters" {
    try expectProblem("src/main.zig:3:5: error: use of undeclared identifier 'x'", "src/main.zig", 3, 5, .@"error", "use of undeclared identifier 'x'");
    try expectProblem("C:\\p\\src\\main.zig:12:1: note: called from here\r", "C:\\p\\src\\main.zig", 12, 1, .note, "called from here");
    try expectProblem("C:/p/a.c:7:10: warning: unused variable 'n' [-Wunused-variable]", "C:/p/a.c", 7, 10, .warning, "unused variable 'n' [-Wunused-variable]");
    try expectProblem("a.c:2:10: fatal error: 'nope.h' file not found", "a.c", 2, 10, .@"error", "'nope.h' file not found");
    try expectProblem("lib/x.h:40: error: no column", "lib/x.h", 40, 1, .@"error", "no column");
    try expectProblem("D:\\w\\b.c(9,3): error: msvc style", "D:\\w\\b.c", 9, 3, .@"error", "msvc style");
    try expectProblem("b.c(9): warning: line only", "b.c", 9, 1, .warning, "line only");
    // a message that holds a severity's word stays whole
    try expectProblem("m.zig:1:2: error: expected 'note: x'", "m.zig", 1, 2, .@"error", "expected 'note: x'");
}

test "problems: lines that report none" {
    for ([_][]const u8{
        "error: the following command failed with 1 compilation errors:",
        "install",
        "└─ install demo",
        "    x;",
        "    ^",
        "C: error: a drive alone",
        "path with:words: error: no line",
        "",
    }) |line| try testing.expect(problems.parseLine(line) == null);
}

test "problems: escapes are taken out, paths made absolute against the root" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // cspell:ignore merror mbad
    const text = "\x1b[1msrc/m.zig:1:2: \x1b[31merror: \x1b[0m\x1b[1mbad\x1b[0m\nnoise\nC:\\abs\\n.c:3:4: note: here\n";
    var out: std.ArrayList(problems.Problem) = .empty;
    try problems.parse(a, text, "C:\\root", &out);
    try testing.expectEqual(@as(usize, 2), out.items.len);
    try testing.expectEqualStrings("C:\\root\\src\\m.zig", out.items[0].path);
    try testing.expectEqualStrings("bad", out.items[0].message);
    try testing.expectEqualStrings("C:\\abs\\n.c", out.items[1].path);
    try testing.expectEqual(problems.Severity.note, out.items[1].severity);
}
