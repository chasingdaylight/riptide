//! Tests: commands of `zig cc` as Clang's (#470): the question for Zig, its
//! answer read, and the command written again.
//! cspell:ignore mcpu nostdlibinc libcxx

const std = @import("std");
const zig_cc = @import("../zig_cc.zig");
const CompileCommands = @import("../CompileCommands.zig");

const testing = std.testing;

fn expectWords(expected: []const u8, words: []const []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings(expected, try CompileCommands.join(arena_state.allocator(), words));
}

test "project zig cc: which commands are its" {
    try testing.expect(zig_cc.isZigCc(&.{ "zig", "cc", "-c", "a.c" }));
    try testing.expect(zig_cc.isZigCc(&.{ "C:/zig/zig.exe", "c++" }));
    try testing.expect(!zig_cc.isZigCc(&.{ "zig", "build-obj" }));
    try testing.expect(!zig_cc.isZigCc(&.{ "clang", "cc" }));
    try testing.expect(!zig_cc.isZigCc(&.{"zig"}));
}

test "project zig cc: what Zig is asked" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try expectWords("cc -target x86_64-linux-musl -mcpu=x86_64_v3 -E -v -x c -", try zig_cc.question(a, &.{ "zig", "cc", "-Wall", "-target", "x86_64-linux-musl", "-mcpu=x86_64_v3", "-DX=1", "-c", "a.c" }));
    try expectWords("cc -E -v -x c++ -", try zig_cc.question(a, &.{ "zig", "cc", "-c", "a.cpp" }));
    try expectWords("c++ --sysroot s -E -v -x c++ -", try zig_cc.question(a, &.{ "zig", "c++", "--sysroot", "s", "a.c" }));
    try expectWords("cc -target -E -v -x c -", try zig_cc.question(a, &.{ "zig", "cc", "-target" }));
}

const said =
    "clang version 22.1.8\r\nTarget: x86_64-unknown-windows-gnu\r\nThread model: posix\r\n (in-process)\r\n \"C:/zig/zig.exe\" -cc1 -triple x86_64-unknown-windows-gnu -D __MSVCRT_VERSION__=0xE00 -v\r\nclang -cc1 version 22.1.8 based upon LLVM\r\n" ++
    "ignoring nonexistent directory \"C:\\zig\\lib\\none\"\r\n#include \"...\" search starts here:\r\n#include <...> search starts here:\r\n" ++
    " C:\\zig\\lib\\libcxx\\include\r\n C:\\zig\\lib\\include\r\n C:\\zig\\lib\\libc\\include\\any\r\nEnd of search list.\r\n# 1 \"stdin.c\"\r\n";

test "project zig cc: its answer, and the command as Clang's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const got = (try zig_cc.answer(a, said)) orelse return error.NoAnswer;
    try testing.expectEqualStrings("x86_64-unknown-windows-gnu", got.triple);
    try testing.expectEqual(@as(usize, 3), got.dirs.len);
    try testing.expect(try zig_cc.answer(a, "error: unknown target\n") == null);
    try testing.expect(try zig_cc.answer(a, "Target: x\n#include <...> search starts here:\n a\n") == null);

    const args: []const []const u8 = &.{ "zig", "c++", "-target", "x86_64-windows-gnu", "-mcpu=baseline", "-DX", "-c", "a.cpp" };
    try expectWords("clang++ --target=x86_64-unknown-windows-gnu -nostdlibinc -isystem C:\\zig\\lib\\libcxx\\include -idirafter C:\\zig\\lib\\libc\\include\\any -D__MSVCRT_VERSION__=0xE00 -DX -c a.cpp", try zig_cc.asClang(a, args, got, 1));
}

test "project zig cc: a database written is read back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text = try zig_cc.write(arena_state.allocator(), &.{.{ .file = "C:\\p\\a b.c", .directory = "C:\\p", .args = &.{ "clang", "-DX=\"y\"" } }});
    var db: CompileCommands = try .parse(testing.allocator, text);
    defer db.deinit();
    try testing.expectEqual(@as(usize, 1), db.entries.len);
    try testing.expectEqualStrings("-DX=\"y\"", db.entries[0].args[1]);
}
