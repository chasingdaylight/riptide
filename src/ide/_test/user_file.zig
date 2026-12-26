//! Tests: the layout saved to the user's file and read back.

const std = @import("std");
const default_layout = @import("../default_layout.zig");
const panels = @import("../../ui/__root__.zig").panels;
const user_file = @import("../user_file.zig");

const testing = std.testing;

test "user file: under APPDATA, none without it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try testing.expect(try user_file.defaultPath(arena.allocator(), &env) == null);
    try env.put("APPDATA", "C:\\Users\\u\\AppData\\Roaming");
    const path = (try user_file.defaultPath(arena.allocator(), &env)) orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, path, "riptide" ++ std.fs.path.sep_str ++ "default.riptide_user"));
}

test "user file: a layout saved is read back the same" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = ".zig-cache/tmp/riptide-user-test/default.riptide_user";
    var tree = try default_layout.build(testing.allocator);
    defer tree.deinit();
    const right = (tree.root.first orelse return error.TestUnexpectedResult).last orelse return error.TestUnexpectedResult;
    tree.focusPanel(right.firstLeaf());
    const text = try panels.config.write(testing.allocator, &tree);
    defer testing.allocator.free(text);
    try user_file.save(testing.allocator, testing.io, .{}, path, text);
    const read = (try user_file.load(arena.allocator(), testing.io, path)) orelse return error.TestUnexpectedResult;
    var back = try panels.config.read(testing.allocator, read);
    defer back.deinit();
    const again = try panels.config.write(testing.allocator, &back);
    defer testing.allocator.free(again);
    try testing.expectEqualStrings(text, again);
    try testing.expectEqualStrings("files", (back.focused.selected_tab orelse return error.TestUnexpectedResult).view);
    try testing.expect(try user_file.load(arena.allocator(), testing.io, ".zig-cache/tmp/riptide-user-test/none") == null);
}
