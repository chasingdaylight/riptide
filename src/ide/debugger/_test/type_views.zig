//! Tests: a stopped C++ program's values by the views of MSVC's library,
//! the project's and the user's (#863).

const std = @import("std");
const build_options = @import("build_options");
const Session = @import("Session.zig");

const testing = std.testing;

const names: []const []const u8 = &.{ "list", "owner", "text", "spot" };

fn expectValues(s: *Session, wants: []const [2][]const u8) !void {
    const found = try s.rows(0, "watches", names, wants);
    for (wants) |w| try testing.expectEqualStrings(w[1], try Session.valueOf(found, w[0]));
}

test "ide debugger type views: MSVC's library's, and the user's before the project's" {
    var s: Session = undefined;
    try s.init(.{ .exe = build_options.library_exe, .src = build_options.library_src }, "stop");
    defer s.deinit();
    try expectValues(&s, &.{ .{ "list", "[3, 5, 8]" }, .{ "spot", "{4, 9}" } });
    const p = if (s.f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    const d = &p.settings.debugging;
    // the project's, then the user's in front of it
    try d.type_views.append(d.arena.allocator(), .{ .pattern = "point", .expr = "y" });
    try expectValues(&s, &.{.{ "spot", "9" }});
    try s.f.frame.user_type_views.readAll("type_view: { type: point, expr: \"x + 1\" }");
    try expectValues(&s, &.{.{ "spot", "5" }});
    // without the library's, the members as they are
    d.stl_type_views = false;
    const found = try s.rows(0, "watches", names, &.{});
    try testing.expect(std.mem.startsWith(u8, try Session.valueOf(found, "list"), "{{{0x"));
    try s.kill();
}
