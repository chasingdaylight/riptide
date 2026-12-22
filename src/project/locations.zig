//! The places in files a line of a tool's output names, for a click to go
//! to: `PATH:LINE:COL` and `PATH:LINE` (Zig's and Clang's messages, and
//! the frames of Zig's stack traces) and `PATH(LINE,COL)` and `PATH(LINE)`
//! (Clang's for MSVC). A path holds a dot or a slash; one with spaces is
//! found only where it begins the line, as a compiler's message begins.

const std = @import("std");
const problems = @import("problems.zig");

const Allocator = std.mem.Allocator;

pub const Location = struct {
    /// The bytes of the line it takes, from the path's first to the last
    /// digit.
    min: usize,
    max: usize,
    path: []const u8,
    /// 1-based, as compilers count.
    line: u32,
    /// 1-based, in bytes; 1 where none is given.
    column: u32 = 1,
};

/// The places `line` names, left to right, in `arena`; their paths are
/// slices of `line`.
pub fn find(arena: Allocator, line: []const u8) Allocator.Error![]const Location {
    var out: std.ArrayList(Location) = .empty;
    // a compiler's message, whose path may hold spaces
    if (problems.parseLine(line)) |p| {
        const min = @intFromPtr(p.path.ptr) - @intFromPtr(line.ptr);
        if (std.mem.findScalar(u8, p.path, ' ') != null) if (after(line, min + p.path.len)) |end| {
            try out.append(arena, .{ .min = min, .max = end.max, .path = p.path, .line = end.line, .column = end.column });
        };
    }
    var i: usize = 0;
    while (i < line.len) : (i += 1) {
        if (line[i] != ':' and line[i] != '(') continue;
        if (out.items.len != 0 and i < out.items[out.items.len - 1].max) continue;
        const end = after(line, i) orelse continue;
        var min = i;
        while (min > 0 and !stops(line[min - 1])) min -= 1;
        const path = line[min..i];
        if (!isPath(path)) continue;
        try out.append(arena, .{ .min = min, .max = end.max, .path = path, .line = end.line, .column = end.column });
        i = end.max - 1;
    }
    return out.items;
}

/// The place of `line` that holds byte `at`, in `arena`.
pub fn at(arena: Allocator, line: []const u8, column: usize) Allocator.Error!?Location {
    for (try find(arena, line)) |l| if (l.min <= column and column < l.max) return l;
    return null;
}

/// The line and column after a path ending at `i`: `:LINE`, `:LINE:COL`,
/// `(LINE)` or `(LINE,COL)`, and where they end; not followed by a letter,
/// a digit or a dot.
fn after(line: []const u8, i: usize) ?struct { max: usize, line: u32, column: u32 } {
    if (i >= line.len) return null;
    const paren = line[i] == '(';
    if (!paren and line[i] != ':') return null;
    const a = digits(line, i + 1) orelse return null;
    var max = a.end;
    var column: u32 = 1;
    const sep: u8 = if (paren) ',' else ':';
    if (max < line.len and line[max] == sep) if (digits(line, max + 1)) |b| {
        column = b.n;
        max = b.end;
    };
    if (paren) {
        if (max >= line.len or line[max] != ')') return null;
        max += 1;
    } else if (max < line.len and (std.ascii.isAlphanumeric(line[max]) or line[max] == '.')) return null;
    return .{ .max = max, .line = a.n, .column = column };
}

fn digits(line: []const u8, from: usize) ?struct { n: u32, end: usize } {
    var end = from;
    while (end < line.len and std.ascii.isDigit(line[end])) end += 1;
    if (end == from) return null;
    const n = std.fmt.parseInt(u32, line[from..end], 10) catch return null;
    return .{ .n = n, .end = end };
}

/// Whether `c` cannot be in a path without spaces.
fn stops(c: u8) bool {
    return switch (c) {
        ' ', '\t', '"', '\'', '`', '<', '>', '(', ')', '[', ']', '{', '}', '|', ',', ';', '=' => true,
        else => false,
    };
}

/// Whether `s` looks like a file's path: a dot or a slash in it, not a
/// web address, not a drive letter alone.
fn isPath(s: []const u8) bool {
    if (s.len < 2 or std.mem.find(u8, s, "://") != null) return false;
    for (s) |c| if (c == '.' or c == '/' or c == '\\') return !std.ascii.isDigit(s[0]) or std.mem.findAny(u8, s, "/\\") != null;
    return false;
}
