//! The name of a type made from a C++ template, as debug information writes
//! it: `vector<int,std::allocator<int> >`, in DWARF with a blank after each
//! comma.

const std = @import("std");

pub const Name = struct {
    /// Before the `<`.
    base: []const u8,
    /// Between the `<` and the last `>`.
    args: []const u8,

    /// Argument `i`, or null past the last.
    pub fn arg(self: Name, i: usize) ?[]const u8 {
        var n: usize = 0;
        var depth: usize = 0;
        var start: usize = 0;
        for (self.args, 0..) |ch, at| switch (ch) {
            '<', '(', '[' => depth += 1,
            '>', ')', ']' => depth -|= 1,
            ',' => if (depth == 0) {
                if (n == i) return std.mem.trim(u8, self.args[start..at], " ");
                n += 1;
                start = at + 1;
            },
            else => {},
        };
        return if (n == i) std.mem.trim(u8, self.args[start..], " ") else null;
    }

    /// Between two arguments, as this name has it.
    pub fn separator(self: Name) []const u8 {
        return separatorOf(self.args);
    }
};

/// What `name` has between two arguments: a blank after the comma in DWARF.
pub fn separatorOf(name: []const u8) []const u8 {
    return if (std.mem.find(u8, name, ", ") != null) ", " else ",";
}

/// The number that an argument is, such as `3` or `3ULL`.
pub fn number(arg: []const u8) ?u64 {
    return std.fmt.parseInt(u64, std.mem.trimEnd(u8, arg, "ulUL"), 10) catch null;
}

/// The parts of `name`; null where it is no template's, or a type within one's.
pub fn split(name: []const u8) ?Name {
    const open = std.mem.findScalar(u8, name, '<') orelse return null;
    var depth: usize = 0;
    for (name[open..], open..) |ch, at| switch (ch) {
        '<' => depth += 1,
        '>' => {
            depth -= 1;
            if (depth != 0) continue;
            return if (at + 1 == name.len) .{ .base = name[0..open], .args = name[open + 1 .. at] } else null;
        },
        else => {},
    };
    return null;
}

const testing = std.testing;

test "eval: the parts of a C++ template's name" {
    const v = split("map<int,pair<int,char>,less<int> >") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("map", v.base);
    try testing.expectEqualStrings("pair<int,char>", v.arg(1) orelse return error.TestUnexpectedResult);
    try testing.expectEqualStrings("less<int>", v.arg(2) orelse return error.TestUnexpectedResult);
    try testing.expectEqual(null, v.arg(3));
    try testing.expectEqualStrings(",", v.separator());
    try testing.expectEqualStrings(", ", (split("map<int, char>") orelse return error.TestUnexpectedResult).separator());
    try testing.expectEqual(null, split("vector<int>::iterator"));
    try testing.expectEqual(null, split("point"));
    try testing.expectEqual(3, number("3"));
    try testing.expectEqual(12, number("12ull"));
    try testing.expectEqual(null, number("N"));
}
