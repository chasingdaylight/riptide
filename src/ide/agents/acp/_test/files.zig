//! Tests: what of a file a read answers, which paths are in the project's
//! folder, and which writes are asked about.

const std = @import("std");
const files = @import("../files.zig");

const testing = std.testing;

test "ide agents acp files: lines from a line, a limit of them" {
    const text = "one\ntwo\nthree\nfour";
    try testing.expectEqualStrings(text, files.lines(text, null, null));
    try testing.expectEqualStrings("two\nthree\nfour", files.lines(text, 2, null));
    try testing.expectEqualStrings("two\n", files.lines(text, 2, 1));
    try testing.expectEqualStrings("three\nfour", files.lines(text, 3, 5));
    try testing.expectEqualStrings("", files.lines(text, 9, null));
}

test "ide agents acp files: inside the folder, by Windows' rules, no way out" {
    const root = "C:\\work\\proj";
    try testing.expect(files.within(root, "C:\\work\\proj\\src\\a.zig"));
    try testing.expect(files.within("C:\\work\\proj\\", "c:/WORK/proj/a.zig"));
    try testing.expect(!files.within(root, "C:\\work\\proj"));
    try testing.expect(!files.within(root, "C:\\work\\project\\a.zig"));
    try testing.expect(!files.within(root, "C:\\work\\proj\\..\\other\\a.zig"));
    try testing.expect(!files.within("", "C:\\a.zig"));
}

test "ide agents acp files: writes of settings and hooks are asked about" {
    const root = "C:\\work\\proj";
    try testing.expect(files.guarded(root, "C:\\work\\proj\\.git\\hooks\\pre-commit"));
    try testing.expect(files.guarded(root, "C:\\work\\proj\\.vscode\\tasks.json"));
    try testing.expect(files.guarded(root, "C:\\work\\proj\\sub\\.Claude\\settings.json"));
    try testing.expect(files.guarded(root, "C:\\work\\proj\\opencode.json"));
    try testing.expect(files.guarded(root, "C:\\work\\proj\\.mcp.json"));
    try testing.expect(!files.guarded(root, "C:\\work\\proj\\src\\git.zig"));
    try testing.expect(!files.guarded(root, "C:\\work\\proj\\.gitignore"));
}
