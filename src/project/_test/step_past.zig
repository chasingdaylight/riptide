//! Tests: what Step Into goes past, read from settings and written back,
//! and its patterns.

const std = @import("std");
const patterns = @import("../../debug/engine/step_past.zig");
const Settings = @import("../Settings.zig");
const Users = @import("../user_debugging.zig").Users;

const testing = std.testing;

const text = "step_past: { function: \"std::*\" }\nstep_past: { file: \"**/include/**\" }\n";

test "step past: the user's and the project's, read and written back" {
    var u: Users = .init(testing.allocator);
    defer u.deinit();
    try u.readAll("infer_parameters: 0\n" ++ text);
    const out = try u.writeAll(testing.allocator);
    defer testing.allocator.free(out);
    try u.readAll(out);
    try testing.expectEqual(@as(usize, 2), u.steps_past.len);
    try testing.expectEqualStrings("std::*", u.steps_past[0].function);
    try testing.expectEqualStrings("**/include/**", u.steps_past[1].file);

    var s: Settings = try .read(testing.allocator, text);
    defer s.deinit();
    const again = try s.write(testing.allocator);
    defer testing.allocator.free(again);
    var t: Settings = try .read(testing.allocator, again);
    defer t.deinit();
    try testing.expectEqualStrings("std::*", t.debugging.steps_past.items[0].function);
    try testing.expectEqualStrings("", t.debugging.steps_past.items[0].file);
}

test "step past: patterns of functions and files" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = "c:/tools/include/c++/vector";
    const Case = struct { s: patterns.StepPast, want: bool };
    for ([_]Case{
        .{ .s = .{ .function = "std::*" }, .want = true },
        .{ .s = .{ .function = "std::vector<int>::push_back" }, .want = true },
        .{ .s = .{ .function = "push_back" }, .want = false },
        .{ .s = .{ .function = "*::push_*" }, .want = true },
        .{ .s = .{ .function = "std::vector<int>::push_bac?" }, .want = true },
        .{ .s = .{ .function = "std::vector<int>::push_back?" }, .want = false },
        .{ .s = .{ .file = "**/Include/**" }, .want = true },
        .{ .s = .{ .file = "C:\\tools\\**" }, .want = true },
        .{ .s = .{ .file = "**/src/**" }, .want = false },
        .{ .s = .{ .function = "std::*", .file = "**/src/**" }, .want = false },
        .{ .s = .{}, .want = false },
    }) |c| try testing.expectEqual(c.want, try patterns.matches(a, c.s, "std::vector<int>::push_back", path));
    try testing.expect(!try patterns.matches(a, .{ .file = "**" }, "f", ""));
    // names have brackets and slashes
    try testing.expect(try patterns.matches(a, .{ .function = "a::*" }, "a::operator/", ""));
    try testing.expect(try patterns.matches(a, .{ .function = "*operator[]" }, "a::operator[]", ""));
}
