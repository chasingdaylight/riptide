//! A target's variables (#699): in the project file one `environment:
//! "NAME=value"` for each, as the RAD Debugger's target has them
//! (`src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools), and in the Targets view one text,
//! where the reference has a row for each: `A=1 "B=two words"`, split at
//! spaces outside quotes, a quote in a value written twice.

const std = @import("std");
const metadesk = @import("rstd").metadesk;

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

/// The variables of the target `n`, in `a`.
pub fn read(a: Allocator, n: *const Node) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var it = n.first;
    while (it) |c| : (it = c.next) {
        if (!std.mem.eql(u8, c.string, "environment")) continue;
        const v = c.first orelse continue;
        const s = try metadesk.escape.raw(a, v.string);
        if (isVariable(s)) try out.append(a, s);
    }
    return out.items;
}

/// The variables as one text to edit, in `a`.
pub fn text(a: Allocator, list: []const []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (list) |s| {
        if (out.items.len != 0) try out.append(a, ' ');
        const quoted = std.mem.findAny(u8, s, " \t\"") != null;
        if (quoted) try out.append(a, '"');
        for (s) |c| try out.appendSlice(a, if (c == '"') "\"\"" else &.{c});
        if (quoted) try out.append(a, '"');
    }
    return out.items;
}

/// The variables of a text edited, in `a`; null where a part is none, or a
/// quote is not closed.
pub fn parse(a: Allocator, s: []const u8) Allocator.Error!?[]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var part: std.ArrayList(u8) = .empty;
    var quoted = false;
    var i: usize = 0;
    while (i <= s.len) : (i += 1) {
        const c: u8 = if (i < s.len) s[i] else ' ';
        if (c == '"') {
            if (quoted and i + 1 < s.len and s[i + 1] == '"') {
                try part.append(a, '"');
                i += 1;
            } else quoted = !quoted;
        } else if ((c == ' ' or c == '\t') and (!quoted or i == s.len)) {
            if (part.items.len == 0) continue;
            if (!isVariable(part.items)) return null;
            try out.append(a, try part.toOwnedSlice(a));
        } else try part.append(a, c);
    }
    return if (quoted) null else out.items;
}

/// Whether `s` is text with a name and an `=` after it.
fn isVariable(s: []const u8) bool {
    if (std.mem.findScalar(u8, s, 0) != null or !std.unicode.utf8ValidateSlice(s)) return false;
    return (std.mem.findScalar(u8, s, '=') orelse 0) != 0;
}

test {
    _ = @import("_test/environment.zig");
}
