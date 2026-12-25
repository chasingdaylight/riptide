//! The values of a form's file as each language writes them: strings,
//! whole numbers, kinds of control, keys and handlers. The one place where the
//! two languages' literals differ.

const std = @import("std");

const keys = @import("../form/keys.zig");
const kinds = @import("../form/kinds.zig");
const syntax = @import("syntax.zig");

const Writer = std.Io.Writer;
const Language = syntax.Language;

/// What Zig's form file names the project's file of handlers by
pub const handlers_name = "handlers";
/// What the standard file's C enumeration of kinds begins with
pub const kind_prefix = "RIPTIDE_";
/// What its C enumeration of keys begins with
pub const key_prefix = "RIPTIDE_KEY_";
/// What its C flags of an anchor's sides begin with
pub const anchor_prefix = "RIPTIDE_ANCHOR_";
/// What its C enumeration of docks begins with
pub const dock_prefix = "RIPTIDE_DOCK_";

/// C's type of a tab control's list of pages
pub const pages_type = "const WCHAR *[]";
/// What Zig's row names its tab control with: `@backingInt(Control.NAME)`
pub const place_function = "@backingInt";

/// A flag of an anchor: a side, or `none`
pub const AnchorFlag = std.meta.FieldEnum(kinds.Anchor);

/// Writes valid UTF-8 `text` as a string literal of `language`
pub fn string(writer: *Writer, language: Language, text: []const u8) Writer.Error!void {
    switch (language) {
        .zig => try writer.print("\"{f}\"", .{std.zig.fmtString(text)}),
        .c => try cWideString(writer, text),
    }
}

/// Writes valid UTF-8 `text` as a wide string literal of C
fn cWideString(writer: *Writer, text: []const u8) Writer.Error!void {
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
        0...8, 11, 12, 14...0x1f, 0x7f...0x9f => try writer.print("\\{o:0>3}", .{c}),
        0xa0...0xffff => try writer.print("\\u{x:0>4}", .{c}),
        0x10000...0x10ffff => try writer.print("\\U{x:0>8}", .{c}),
        else => try writer.writeByte(@intCast(c)),
    };
    try writer.writeByte('"');
}

/// A name of an enumeration of the standard files: `.label`; `RIPTIDE_LABEL`
pub fn tag(writer: *Writer, language: Language, value: anytype) Writer.Error!void {
    return prefixed(writer, language, kind_prefix, value);
}

/// A key of a shortcut: `.o`; `RIPTIDE_KEY_O`
pub fn key(writer: *Writer, language: Language, k: keys.Key) Writer.Error!void {
    return prefixed(writer, language, key_prefix, k);
}

// a name of an enumeration whose C names begin with `prefix`
fn prefixed(writer: *Writer, language: Language, prefix: []const u8, value: anytype) Writer.Error!void {
    switch (language) {
        .zig => try writer.print(".{t}", .{value}),
        .c => {
            try writer.writeAll(prefix);
            for (@tagName(value)) |c| try writer.writeByte(std.ascii.toUpper(c));
        },
    }
}

/// An anchor: `.{ .right = true, .bottom = true }`; `RIPTIDE_ANCHOR_RIGHT | RIPTIDE_ANCHOR_BOTTOM`
pub fn anchor(writer: *Writer, language: Language, a: kinds.Anchor) Writer.Error!void {
    var first = true;
    if (language == .zig) try writer.writeAll(".{");
    inline for (comptime std.enums.values(AnchorFlag)) |f| {
        if (@field(a, @tagName(f))) {
            // no trailing comma in Zig, so that zig fmt keeps it on one line
            switch (language) {
                .zig => try writer.print("{s} .{s} = true", .{ if (first) "" else ",", @tagName(f) }),
                .c => {
                    if (!first) try writer.writeAll(" | ");
                    try prefixed(writer, language, anchor_prefix, f);
                },
            }
            first = false;
        }
    }
    switch (language) {
        .zig => try writer.writeAll(if (first) "}" else " }"),
        .c => if (first) try writer.writeByte('0'),
    }
}

/// A dock: `.top`; `RIPTIDE_DOCK_TOP`
pub fn dock(writer: *Writer, language: Language, d: kinds.Dock) Writer.Error!void {
    return prefixed(writer, language, dock_prefix, d);
}

/// A tab control's pages: `&.{ "General", "Advanced" }`; `(const WCHAR *[]){L"General", L"Advanced"}`
pub fn pages(writer: *Writer, language: Language, titles: []const []const u8) Writer.Error!void {
    // as zig fmt has a list of one, without spaces in its braces
    const space = if (language == .zig and titles.len > 1) " " else "";
    try writer.print("{s}{s}", .{ if (language == .zig) "&.{" else "(" ++ pages_type ++ "){", space });
    for (titles, 0..) |title, i| {
        if (i != 0) try writer.writeAll(", ");
        try string(writer, language, title);
    }
    try writer.print("{s}}}", .{space});
}

/// The tab control a control is on a page of: `@backingInt(Control.tabs1)`; `HELLO_TABS1`
pub fn tab(writer: *Writer, language: Language, name: []const u8) Writer.Error!void {
    switch (language) {
        .zig => try writer.print(place_function ++ "(Control.{s})", .{name}),
        .c => try writer.writeAll(name),
    }
}

pub fn kind(writer: *Writer, language: Language, k: kinds.Kind) Writer.Error!void {
    return tag(writer, language, k);
}

/// A setting: `true` or `false`, in both languages
pub fn boolean(writer: *Writer, value: bool) Writer.Error!void {
    try writer.writeAll(if (value) "true" else "false");
}

pub fn handler(writer: *Writer, language: Language, function: []const u8) Writer.Error!void {
    switch (language) {
        .zig => try writer.print(handlers_name ++ ".{s}", .{function}),
        .c => try writer.writeAll(function),
    }
}

/// A menu item's letter, an ASCII letter or digit: `'F'`, in both languages
pub fn letter(writer: *Writer, c: u8) Writer.Error!void {
    try writer.print("'{c}'", .{c});
}

pub const ValueError = error{ NotAString, NotAWideString, BadEscape, NotUtf8, NotAWholeNumber, OutOfRange, NotAKind, NotAName, NotABoolean, NotAHandler, NotALetter, NotAKey, NotADock, NotAnAnchor, OutOfMemory };

/// The text of a string literal of `language`, `literal` as written, in UTF-8
pub fn readString(arena: std.mem.Allocator, language: Language, literal: []const u8) ValueError![]const u8 {
    switch (language) {
        .zig => {
            const text = std.zig.string_literal.parseAlloc(arena, literal) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return error.BadEscape,
            };
            if (!std.unicode.utf8ValidateSlice(text)) return error.NotUtf8;
            return text;
        },
        .c => return readCWide(arena, literal),
    }
}

/// The text of C's `L"..."`, with the escapes `cWideString` writes and C's octal and `\x`
fn readCWide(arena: std.mem.Allocator, literal: []const u8) ValueError![]const u8 {
    if (!std.mem.startsWith(u8, literal, "L\"") or !std.mem.endsWith(u8, literal, "\"") or literal.len < 3) return error.NotAWideString;
    const body = literal[2 .. literal.len - 1];
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < body.len) {
        const c = body[i];
        if (c != '\\') {
            try out.append(arena, c);
            i += 1;
            continue;
        }
        if (i + 1 >= body.len) return error.BadEscape;
        const e = body[i + 1];
        i += 2;
        const point: u21 = switch (e) {
            '"', '\\', '\'', '?' => e,
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            'a' => 7,
            'b' => 8,
            'f' => 12,
            'v' => 11,
            'u', 'U', 'x' => hex: {
                const digits: usize = switch (e) {
                    'u' => 4,
                    'U' => 8,
                    else => count: {
                        var n: usize = 0;
                        while (i + n < body.len and std.ascii.isHex(body[i + n])) n += 1;
                        break :count n;
                    },
                };
                if (digits == 0 or i + digits > body.len) return error.BadEscape;
                const value = std.fmt.parseInt(u21, body[i .. i + digits], 16) catch return error.BadEscape;
                i += digits;
                break :hex value;
            },
            '0'...'7' => octal: {
                var n: usize = 1;
                while (n < 3 and i - 1 + n < body.len and body[i - 1 + n] >= '0' and body[i - 1 + n] <= '7') n += 1;
                const value = std.fmt.parseInt(u21, body[i - 1 .. i - 1 + n], 8) catch return error.BadEscape;
                i += n - 1;
                break :octal value;
            },
            else => return error.BadEscape,
        };
        var buf: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(point, &buf) catch return error.BadEscape;
        try out.appendSlice(arena, buf[0..len]);
    }
    if (!std.unicode.utf8ValidateSlice(out.items)) return error.NotUtf8;
    return out.items;
}

/// A whole number in decimal, with a `-` before it or not
pub fn readNumber(comptime T: type, text: []const u8) ValueError!T {
    const digits = if (std.mem.startsWith(u8, text, "-")) text[1..] else text;
    if (digits.len == 0) return error.NotAWholeNumber;
    for (digits) |c| {
        if (!std.ascii.isDigit(c)) return error.NotAWholeNumber;
    }
    return std.fmt.parseInt(T, text, 10) catch error.OutOfRange;
}

/// The kind a name of the standard file's enumeration says: `.label`; `RIPTIDE_LABEL`
pub fn readKind(language: Language, text: []const u8) ValueError!kinds.Kind {
    return readTag(kinds.Kind, language, text) catch error.NotAKind;
}

/// The value of the standard files' enumeration `E` that `text` names (see `tag`)
pub fn readTag(comptime E: type, language: Language, text: []const u8) ValueError!E {
    return readPrefixed(E, language, kind_prefix, text);
}

/// The key `text` names (see `key`)
pub fn readKey(language: Language, text: []const u8) ValueError!keys.Key {
    return readPrefixed(keys.Key, language, key_prefix, text) catch error.NotAKey;
}

/// The dock `text` names (see `dock`)
pub fn readDock(language: Language, text: []const u8) ValueError!kinds.Dock {
    return readPrefixed(kinds.Dock, language, dock_prefix, text) catch error.NotADock;
}

/// C: the flag of an anchor `text` names, `RIPTIDE_ANCHOR_RIGHT`
pub fn readAnchorFlag(text: []const u8) ValueError!AnchorFlag {
    return readPrefixed(AnchorFlag, .c, anchor_prefix, text) catch error.NotAnAnchor;
}

fn readPrefixed(comptime E: type, language: Language, prefix: []const u8, text: []const u8) ValueError!E {
    for (std.enums.values(E)) |value| {
        var buf: [32]u8 = undefined;
        var writer: Writer = .fixed(&buf);
        prefixed(&writer, language, prefix, value) catch continue;
        if (std.mem.eql(u8, writer.buffered(), text)) return value;
    }
    return error.NotAName;
}

/// `true` or `false`
pub fn readBoolean(text: []const u8) ValueError!bool {
    if (std.mem.eql(u8, text, "true")) return true;
    if (std.mem.eql(u8, text, "false")) return false;
    return error.NotABoolean;
}

/// A letter or digit in quotes, `'F'`
pub fn readLetter(text: []const u8) ValueError!u8 {
    if (text.len != 3 or text[0] != '\'' or text[2] != '\'' or !std.ascii.isAlphanumeric(text[1])) return error.NotALetter;
    return text[1];
}
