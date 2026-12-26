//! Tests: the containers of the C++ libraries by their views (#875): LLVM's
//! as `zig c++` builds them, and GCC's as made-up types of its layout.
// cspell:ignore nullopt

const std = @import("std");
const build_options = @import("build_options");
const Session = @import("Session.zig");

const testing = std.testing;

const Value = [2][]const u8;

const libcxx = [_]Value{
    .{ "numbers", "[3, 5, 8]" },
    .{ "none", "[]" },
    .{ "small", "\"short text\"" },
    .{ "large", "\"a text too long to be kept in the string itself\"" },
    .{ "wide", "\"wide\"" },
    .{ "view", "\"text\"" },
    .{ "some", "12" },
    .{ "nothing", "\"nullopt\"" },
    .{ "three", "[1, 2, 3]" },
    .{ "part", "[5, 8]" },
    .{ "all", "[1, 2, 3]" },
    .{ "chain", "[10, 20, 30]" },
    .{ "ages", "[{1, 10}, {2, 20}, {3, 30}, {4, 40}, {5, 50}]" },
    .{ "twice", "[{1, 'b' (98)}, {1, 'c' (99)}]" },
    .{ "marks", "[7, 8, 9]" },
    .{ "empty", "[]" },
    .{ "table", "[{1, 100}]" },
    .{ "bag", "[42]" },
    .{ "nested", "[{\"one\", [1]}, {\"two\", [1, 2]}]" },
    .{ "ages[1].second", "20" },
    .{ "nested[1].second[1]", "2" },
    .{ "owner->y", "9" },
    .{ "shared->x", "6" },
    .{ "watcher->x", "6" },
};

const gnu_cxx = [_]Value{
    .{ "numbers", "[3, 5, 8]" },
    .{ "none", "[]" },
    .{ "small", "\"short text\"" },
    .{ "view", "\"text\"" },
    .{ "some", "12" },
    .{ "nothing", "\"nullopt\"" },
    .{ "three", "[1, 2, 3]" },
    .{ "part", "[5, 8]" },
    .{ "all", "[3, 5, 8]" },
    .{ "chain", "[10, 20, 30]" },
    .{ "ages", "[{1, \"one\"}, {2, \"two\"}, {3, \"three\"}]" },
    .{ "empty", "[]" },
    .{ "bag", "[42, 43]" },
    .{ "ages[2].first", "3" },
    .{ "marks[0]->y", "9" },
    .{ "owner->y", "9" },
    .{ "shared->x", "4" },
};

/// `value` without where its texts are.
fn withoutAddresses(gpa: std.mem.Allocator, value: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var rest = value;
    while (std.mem.find(u8, rest, "\" (0x")) |i| {
        try out.appendSlice(gpa, rest[0 .. i + 1]);
        const end = std.mem.findScalarPos(u8, rest, i, ')') orelse return error.TestUnexpectedResult;
        rest = rest[end + 1 ..];
    }
    try out.appendSlice(gpa, rest);
    return out.toOwnedSlice(gpa);
}

fn expectViews(exe: []const u8, src: []const u8, comptime values: []const Value) !void {
    var s: Session = undefined;
    try s.init(.{ .exe = exe, .src = src }, "stop");
    defer s.deinit();
    var names: [values.len][]const u8 = undefined;
    for (values, &names) |v, *n| n.* = v[0];
    const found = try s.rows(0, "watches", &names, values);
    var wrong = false;
    for (values) |v| {
        const got = try Session.valueOf(found, v[0]);
        const plain = try withoutAddresses(testing.allocator, got);
        defer testing.allocator.free(plain);
        if (std.mem.eql(u8, plain, v[1])) continue;
        wrong = true;
        std.debug.print("{s}: {s}, not {s}\n", .{ v[0], got, v[1] });
    }
    try testing.expect(!wrong);
    try s.kill();
}

test "ide debugger type views: libc++'s containers, with a PDB" {
    try expectViews(build_options.libcxx_exe, build_options.libcxx_src, &libcxx);
}

test "ide debugger type views: libc++'s containers, with DWARF" {
    try expectViews(build_options.libcxx_dwarf_exe, build_options.libcxx_src, &libcxx);
}

test "ide debugger type views: libc++'s containers of 32 bits" {
    try expectViews(build_options.libcxx_x86_exe, build_options.libcxx_src, &libcxx);
}

test "ide debugger type views: containers laid out as GCC's, with a PDB" {
    try expectViews(build_options.gnu_cxx_exe, build_options.gnu_cxx_src, &gnu_cxx);
}

test "ide debugger type views: containers laid out as GCC's, with DWARF" {
    try expectViews(build_options.gnu_cxx_dwarf_exe, build_options.gnu_cxx_src, &gnu_cxx);
}
