//! The expression of a line under an offset: the name, member chain or
//! subscript the mouse is on, for the value hover. Ported from the RAD
//! Debugger's `txt_expr_off_range_from_line_off_range_string_tokens`
//! (`src/text/text.c`, commit d33d0a49; MIT, Copyright (c) Epic Games
//! Tools), over one line's tokens.

const std = @import("std");
const tokens = @import("tokens.zig");

const Token = tokens.Token;

/// A range of bytes of the line; empty for none.
pub const Range = struct { min: usize = 0, max: usize = 0 };

fn is(line: []const u8, t: Token, s: []const u8) bool {
    return t.kind == .symbol and std.mem.eql(u8, line[t.min..t.max], s);
}

/// The range of the expression whose last token holds `off` in `line`,
/// split into `list`; empty where it ends on no name, number or `]`.
pub fn fromOff(line: []const u8, list: []const Token, off: usize) Range {
    // the token holding `off`, if an expression can end there
    var pt: ?usize = null;
    for (list, 0..) |t, i| if (t.min <= off and off < t.max) {
        const ender = switch (t.kind) {
            .identifier, .numeric, .keyword, .meta => true,
            .symbol => is(line, t, "]"),
            else => false,
        };
        if (ender) pt = i;
        break;
    };
    var end = pt orelse return .{};

    // closing brackets after it
    while (end + 1 < list.len and is(line, list[end + 1], "]")) end += 1;
    var result: Range = .{ .min = list[end].min, .max = list[end].max };

    // back to a plausible start
    var nest: i32 = 0;
    var i = end + 1;
    while (i > 0) {
        i -= 1;
        const t = list[i];
        var include = false;
        switch (t.kind) {
            .symbol => {
                const open = is(line, t, "[");
                const close = is(line, t, "]");
                if (open) nest -= 1;
                if (close) nest += 1;
                include = open or close or is(line, t, "::") or is(line, t, ".") or is(line, t, "->");
            },
            .identifier, .numeric => include = true,
            else => {},
        }
        if (include) {
            result.min = @min(result.min, t.min);
            result.max = @max(result.max, t.max);
        } else if (nest == 0) break;
    }

    // a number alone is no expression
    if (list[end].kind == .numeric and result.min == list[end].min and result.max == list[end].max) return .{};
    return result;
}

/// The text of the expression at `off` in `line` of a file in `lang`;
/// empty for none. `scratch` holds the tokens.
pub fn textAt(scratch: std.mem.Allocator, lang: tokens.Lang, line: []const u8, off: usize) std.mem.Allocator.Error![]const u8 {
    const list = try tokens.fromLine(scratch, lang, line);
    const r = fromOff(line, list, off);
    return line[r.min..r.max];
}
