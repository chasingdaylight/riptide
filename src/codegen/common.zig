//! What the code generators share

const std = @import("std");

const kinds = @import("../form/kinds.zig");

const Writer = std.Io.Writer;

/// The ID of a form's first control; the others follow in order
pub const first_id = 1001;

/// The point size of a form's font
pub const font_points = 9;
pub const font_face = "Segoe UI";

/// A name and the text that replaces it in a template
pub const Var = struct { u8, []const u8 };

/// Writes `text`, replacing each `$` and the letter after it with the
/// variable of that letter.
/// Panics when `text` names a variable that `vars` does not have: the
/// templates are part of the program.
pub fn template(writer: *Writer, text: []const u8, vars: []const Var) Writer.Error!void {
    var rest = text;
    while (std.mem.findScalar(u8, rest, '$')) |at| {
        try writer.writeAll(rest[0..at]);
        const key = rest[at + 1];
        const value = for (vars) |v| {
            if (v[0] == key) break v[1];
        } else std.debug.panic("template variable ${c} is not set", .{key});
        try writer.writeAll(value);
        rest = rest[at + 2 ..];
    }
    try writer.writeAll(rest);
}

/// `name` in upper case, allocated in `arena`
pub fn upper(arena: std.mem.Allocator, name: []const u8) error{OutOfMemory}![]const u8 {
    return std.ascii.allocUpperString(arena, name);
}

/// Writes valid UTF-8 `text` as a wide string literal of C
pub fn cWideString(writer: *Writer, text: []const u8) Writer.Error!void {
    try writer.writeAll("L\"");
    var it = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (it.nextCodepoint()) |c| switch (c) {
        '"' => try writer.writeAll("\\\""),
        '\\' => try writer.writeAll("\\\\"),
        '\n' => try writer.writeAll("\\n"),
        '\r' => try writer.writeAll("\\r"),
        '\t' => try writer.writeAll("\\t"),
        // a trigraph, where a compiler still reads them
        '?' => try writer.writeAll("\\?"),
        // octal: at most three digits, so the next character is never read into it
        0...8, 11, 12, 14...0x1f, 0x7f => try writer.print("\\{o:0>3}", .{c}),
        0x80...0x9f => try writer.print("\\{o:0>3}", .{c}),
        0xa0...0xffff => try writer.print("\\u{x:0>4}", .{c}),
        0x10000...0x10ffff => try writer.print("\\U{x:0>8}", .{c}),
        else => try writer.writeByte(@intCast(c)),
    };
    try writer.writeByte('"');
}

/// Writes `list` as an expression of the styles' names, which both languages read alike
pub fn styles(writer: *Writer, list: []const kinds.Style) Writer.Error!void {
    if (list.len == 0) return writer.writeByte('0');
    for (list, 0..) |style, i| {
        if (i != 0) try writer.writeAll(" | ");
        try writer.writeAll(style.name);
    }
}

/// Writes valid UTF-8 `text` as a string literal of Zig
pub fn zigString(writer: *Writer, text: []const u8) Writer.Error!void {
    try writer.print("\"{f}\"", .{std.zig.fmtString(text)});
}

test template {
    var buf: [64]u8 = undefined;
    var writer: Writer = .fixed(&buf);
    try template(&writer, "$F_create($F *form);", &.{.{ 'F', "Main" }});
    try std.testing.expectEqualStrings("Main_create(Main *form);", writer.buffered());
}

test cWideString {
    var buf: [64]u8 = undefined;
    var writer: Writer = .fixed(&buf);
    try cWideString(&writer, "a\"b\\\n\x01é😀?");
    try std.testing.expectEqualStrings("L\"a\\\"b\\\\\\n\\001\\u00e9\\U0001f600\\?\"", writer.buffered());
}
