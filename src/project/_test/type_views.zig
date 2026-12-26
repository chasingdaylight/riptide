//! Tests: type views read from settings and written back.

const std = @import("std");
const Users = @import("../user_debugging.zig").Users;
const Settings = @import("../Settings.zig");

const testing = std.testing;

const text = "type_view: { type: \"list<?>\", expr: \"first ? \\\"some\\\" : \\\"none\\\"\" }\n";

test "type views: the user's, read and written back" {
    var u: Users = .init(testing.allocator);
    defer u.deinit();
    try u.readAll("infer_parameters: 0\n" ++ text);
    const out = try u.writeAll(testing.allocator);
    defer testing.allocator.free(out);
    try u.readAll(out);
    try testing.expectEqual(@as(usize, 1), u.type_views.len);
    try testing.expectEqualStrings("list<?>", u.type_views[0].pattern);
    try testing.expectEqualStrings("first ? \"some\" : \"none\"", u.type_views[0].expr);
}

test "type views: the project's, and those of MSVC's library, read and written back" {
    var s: Settings = try .read(testing.allocator, text ++ "use_default_stl_type_views: 0\n");
    defer s.deinit();
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    var again: Settings = try .read(testing.allocator, out);
    defer again.deinit();
    try testing.expect(!again.debugging.stl_type_views);
    try testing.expectEqualStrings("list<?>", again.debugging.type_views.items[0].pattern);
    var none: Settings = try .read(testing.allocator, "");
    defer none.deinit();
    try testing.expect(none.debugging.stl_type_views);
}
