//! Tests: the static analysis's commands, and the problems of their output.

const std = @import("std");
const analysis = @import("../analysis.zig");
const problems = @import("../problems.zig");

const testing = std.testing;

test "project analysis: clang-tidy runs the checks that are on" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var on: analysis.Enabled = .full;
    const both = (try analysis.tidyArgs(a, "clang-tidy", "C:/p/a.c", "C:/p", on, &.{})) orelse return error.TestUnexpectedResult;
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "clang-tidy", "--quiet", "--checks=clang-analyzer-*,-clang-diagnostic-*", "-p=C:/p", "C:/p/a.c" }), both);
    on.remove(.clang_analyzer);
    const tidy = (try analysis.tidyArgs(a, "clang-tidy", "a.c", "", on, &.{})) orelse return error.TestUnexpectedResult;
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "clang-tidy", "--quiet", "--checks=-clang-analyzer-*,-clang-diagnostic-*", "a.c", "--" }), tidy);
    on.remove(.clang_tidy);
    try testing.expect(try analysis.tidyArgs(a, "clang-tidy", "a.c", "", on, &.{}) == null);
    on.insert(.clang_analyzer);
    const analyzer = (try analysis.tidyArgs(a, "clang-tidy", "a.c", "", on, &.{})) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("--checks=-*,clang-analyzer-*,-clang-diagnostic-*", analyzer[2]);
}

test "project analysis: what the project's .clang-tidy turns off stays off" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var alone: analysis.Enabled = .full;
    alone.remove(.clang_tidy);
    // the configuration's checks, and what is asked for with clang-tidy's own checks and without
    const cases = [_][3][]const u8{
        .{ "", "clang-analyzer-*", "clang-analyzer-*" },
        .{ "'-*,bugprone-*'", "bugprone-*,clang-analyzer-*", "clang-analyzer-*" },
        .{ "'-clang-analyzer-deadcode.DeadStores'", "clang-analyzer-*,-clang-analyzer-deadcode.DeadStores", "clang-analyzer-*,-clang-analyzer-deadcode.DeadStores" },
        .{ "'bugprone-*,-clang-analyzer-*'", "bugprone-*,clang-analyzer-*,-clang-analyzer-*", "clang-analyzer-*,-clang-analyzer-*" },
        .{ "\"-*,\\nclang-analyzer-*,\\n-*DeadStores\\n\"", "clang-analyzer-*,-*DeadStores", "clang-analyzer-*,-*DeadStores" },
        .{ "'clang-analyzer-core.*'", "clang-analyzer-core.*", "clang-analyzer-core.*" },
        .{ "'*,-clang-analyzer-core.*'", "*,-clang-analyzer-core.*", "clang-analyzer-*,-clang-analyzer-core.*" },
    };
    for (cases) |c| {
        const own = try analysis.checksOf(a, try a.print("---\r\nChecks:          {s}\r\nWarningsAsErrors: ''\r\n", .{c[0]}));
        const both = (try analysis.tidyArgs(a, "clang-tidy", "a.c", "", .full, own)) orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings(try a.print("--checks={s},-clang-diagnostic-*", .{c[1]}), both[2]);
        const analyzer = (try analysis.tidyArgs(a, "clang-tidy", "a.c", "", alone, own)) orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings(try a.print("--checks=-*,{s},-clang-diagnostic-*", .{c[2]}), analyzer[2]);
    }
    try testing.expectEqual(0, (try analysis.checksOf(a, "Error: no such file\n")).len);
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "clang-tidy", "--dump-config", "-p=C:/p", "a.c" }), try analysis.tidyConfigArgs(a, "clang-tidy", "a.c", "C:/p"));
}

test "project analysis: ast-check's problems are the file's, a check build's made absolute" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ast =
        \\<stdin>:1:12: error: expected ';' after declaration
        \\const a = 1
        \\           ^
        \\<stdin>:3:5: note: declared here
        \\
    ;
    const found = try analysis.parse(a, ast, "C:/p", "C:/p/a.zig", "ast-check");
    try testing.expectEqual(@as(usize, 2), found.len);
    try testing.expectEqualStrings("C:/p/a.zig", found[0].path);
    try testing.expectEqual(@as(u32, 12), found[0].column);
    try testing.expectEqualStrings("expected ';' after declaration", found[0].message);
    try testing.expectEqualStrings("ast-check", found[0].source);
    try testing.expectEqual(problems.Severity.note, found[1].severity);

    const build = "src/main.zig:4:9: error: unused local constant\nerror: the following command failed with 1 compilation errors:\n";
    const built = try analysis.parse(a, build, "C:/p", "", "check build");
    try testing.expectEqual(@as(usize, 1), built.len);
    try testing.expectEqualStrings(try std.Io.Dir.path.resolveAlloc(a, &.{ "C:/p", "src/main.zig" }), built[0].path);
    try testing.expectEqualStrings("check build", built[0].source);

    const tidy = "C:\\p\\a.c:2:3: warning: Value stored to 'x' is never read [clang-analyzer-deadcode.DeadStores]\n    x = 2;\n    ^\n";
    const tidied = try analysis.parse(a, tidy, "C:/p", "", "clang-tidy");
    try testing.expectEqual(@as(usize, 1), tidied.len);
    try testing.expectEqualStrings("Value stored to 'x' is never read [clang-analyzer-deadcode.DeadStores]", tidied[0].message);
}

test "project analysis: commands of the Zig checks" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "zig", "ast-check", "--color", "off" }), try analysis.astCheckArgs(a, "zig"));
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "zig", "build", "check", "--color", "off", "--summary", "none" }), try analysis.checkBuildArgs(a, "zig", "check"));
}
