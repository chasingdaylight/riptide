//! Which fields of what the interface keeps are written for its next code
//! (#787): each test names all the fields of a type, so that one added
//! fails here until it is written too, or is listed as begun again.

const std = @import("std");

/// `T`'s fields are those of `written`, which its written form has, and of
/// `anew`, which begin again or are made from the others.
pub fn expect(comptime T: type, written: []const []const u8, anew: []const []const u8) !void {
    const names = @typeInfo(T).@"struct".field_names;
    var bad = false;
    for (names) |n| {
        const at = @as(usize, @intFromBool(has(written, n))) + @intFromBool(has(anew, n));
        if (at == 1) continue;
        bad = true;
        std.debug.print("{s}.{s} is {s}: write it in src/ide/saved, or list it as begun again\n", .{ @typeName(T), n, if (at == 0) "not listed" else "listed twice" });
    }
    for ([_][]const []const u8{ written, anew }) |list| for (list) |n| if (!has(names, n)) {
        bad = true;
        std.debug.print("{s} has no field {s} any more\n", .{ @typeName(T), n });
    };
    if (bad) return error.TestUnexpectedResult;
}

fn has(list: []const []const u8, name: []const u8) bool {
    for (list) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}
