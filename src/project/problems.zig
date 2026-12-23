//! The problems a compiler reports in its output: each line of the form
//! `PATH:LINE:COL: SEVERITY: MESSAGE` (Zig's and Clang's, the column
//! optional, a Windows drive letter in the path allowed) or
//! `PATH(LINE,COL): SEVERITY: MESSAGE` (Clang's for MSVC), SEVERITY being
//! `error`, `fatal error`, `warning` or `note`. Other lines are passed over.

const std = @import("std");

const Allocator = std.mem.Allocator;
const path_mod = std.Io.Dir.path;

pub const Severity = enum { @"error", warning, note };

pub const Problem = struct {
    path: []const u8,
    /// 1-based, as compilers count.
    line: u32,
    /// 1-based, in bytes; 1 when the compiler gave none.
    column: u32 = 1,
    /// Where it ends on its line, 1-based, in bytes, past its last; 0
    /// where it is not known.
    end_column: u32 = 0,
    severity: Severity,
    message: []const u8,
    /// The check that found it (`analysis.sourceName`); empty for the
    /// build's and the servers'.
    source: []const u8 = "",
};

const markers = [_]struct { text: []const u8, severity: Severity }{
    .{ .text = "fatal error: ", .severity = .@"error" },
    .{ .text = "error: ", .severity = .@"error" },
    .{ .text = "warning: ", .severity = .warning },
    .{ .text = "note: ", .severity = .note },
};

/// The problem `line` reports, if it reports one; its strings are slices
/// of `line`, which has no escape sequences.
pub fn parseLine(line: []const u8) ?Problem {
    const trimmed = std.mem.trimEnd(u8, line, "\r\n");
    var at: usize = 0;
    while (std.mem.findPos(u8, trimmed, at, ": ")) |colon| : (at = colon + 1) {
        const rest = trimmed[colon + 2 ..];
        for (markers) |m| {
            if (!std.mem.startsWith(u8, rest, m.text)) continue;
            var p = location(trimmed[0..colon]) orelse break;
            p.severity = m.severity;
            p.message = std.mem.trim(u8, rest[m.text.len..], " ");
            return p;
        }
    }
    return null;
}

/// The path, line and column of `head`: `PATH:LINE:COL`, `PATH:LINE` or
/// `PATH(LINE,COL)`.
fn location(head: []const u8) ?Problem {
    if (std.mem.endsWith(u8, head, ")")) {
        const open = std.mem.findScalarLast(u8, head, '(') orelse return null;
        const inner = head[open + 1 .. head.len - 1];
        const comma = std.mem.findScalar(u8, inner, ',');
        const line = number(if (comma) |c| inner[0..c] else inner) orelse return null;
        const column = if (comma) |c| number(inner[c + 1 ..]) orelse return null else 1;
        return located(head[0..open], line, column);
    }
    const last = std.mem.findScalarLast(u8, head, ':') orelse return null;
    const n = number(head[last + 1 ..]) orelse return null;
    const before = head[0..last];
    if (std.mem.findScalarLast(u8, before, ':')) |second| if (number(before[second + 1 ..])) |line| {
        if (located(before[0..second], line, n)) |p| return p;
    };
    return located(before, n, 1);
}

fn located(path: []const u8, line: u32, column: u32) ?Problem {
    // a drive letter alone is no path
    if (path.len == 0 or (path.len == 1 and std.ascii.isAlphabetic(path[0]))) return null;
    if (std.mem.trim(u8, path, " ").len != path.len) return null;
    return .{ .path = path, .line = line, .column = column, .severity = .@"error", .message = "" };
}

fn number(s: []const u8) ?u32 {
    if (s.len == 0) return null;
    return std.fmt.parseInt(u32, s, 10) catch null;
}

/// `line` without the escape sequences that color a terminal's text, in
/// `out`, which is at least as long.
pub fn stripEscapes(out: []u8, line: []const u8) []const u8 {
    var n: usize = 0;
    var i: usize = 0;
    while (i < line.len) {
        if (line[i] == 0x1b and i + 1 < line.len and line[i + 1] == '[') {
            i += 2;
            while (i < line.len and !std.ascii.isAlphabetic(line[i])) i += 1;
            i += 1;
            continue;
        }
        out[n] = line[i];
        n += 1;
        i += 1;
    }
    return out[0..n];
}

/// The problems of the whole lines of `text`, their strings in `arena` and
/// their paths made absolute against `root` where they are relative.
pub fn parse(arena: Allocator, text: []const u8, root: []const u8, out: *std.ArrayList(Problem)) Allocator.Error!void {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const clean = stripEscapes(try arena.alloc(u8, raw.len), raw);
        const p = parseLine(clean) orelse continue;
        var copy = p;
        copy.path = try resolve(arena, root, p.path);
        try out.append(arena, copy);
    }
}

/// `path` against `root` when it is relative and `root` is given.
fn resolve(arena: Allocator, root: []const u8, path: []const u8) Allocator.Error![]const u8 {
    if (root.len == 0 or path_mod.isAbsolute(path)) return path_mod.resolveAlloc(arena, &.{path});
    return path_mod.resolveAlloc(arena, &.{ root, path });
}
