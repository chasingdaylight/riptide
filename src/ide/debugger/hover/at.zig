//! The expression of a text at a place: the selection where the place is
//! in it, else the expression whose last token holds the place
//! (`expr_range.zig`). After the "mouse -> expression range info" of
//! `rd_code_slice` (`src/raddbg/raddbg_widgets.c`) and
//! `toggle_watch_expr_at_cursor` (`src/raddbg/raddbg_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const text = @import("rstd").text;
const syntax = @import("../../../syntax/__root__.zig");
const expr_range = @import("expr_range.zig");

const Allocator = std.mem.Allocator;

/// An expression, and whether it was selected rather than found.
pub const Found = struct { text: []const u8, explicit: bool };

/// The expression at `off` of `buf`, a file named `path`, in `a`: the
/// selection's part on `off`'s line where `off` is in it.
pub fn mouse(a: Allocator, buf: *const text.Buffer, path: []const u8, off: u64) Allocator.Error!?Found {
    const sel = buf.primarySelection().range();
    const line = buf.lineRange(buf.lineOf(off));
    if (sel.min != sel.max and sel.min <= off and off < sel.max) {
        const r: text.Range = .{ .min = @max(sel.min, line.min), .max = @min(sel.max, line.max) };
        if (r.max <= r.min) return null;
        return .{ .text = try buf.slice(a, r), .explicit = true };
    }
    return found(a, buf, path, line, off);
}

/// The expression at the primary cursor of `buf`: its selection, else the
/// expression the cursor is on or just after.
pub fn cursor(a: Allocator, buf: *const text.Buffer, path: []const u8) Allocator.Error!?Found {
    const sel = buf.primarySelection();
    if (!sel.isEmpty()) return .{ .text = try buf.slice(a, sel.range()), .explicit = true };
    const line = buf.lineRange(buf.lineOf(sel.cursor));
    if (try found(a, buf, path, line, sel.cursor)) |f| return f;
    // the cursor just after a name, as after typing it
    if (sel.cursor > line.min) return found(a, buf, path, line, sel.cursor - 1);
    return null;
}

fn found(a: Allocator, buf: *const text.Buffer, path: []const u8, line: text.Range, off: u64) Allocator.Error!?Found {
    const line_text = try buf.slice(a, line);
    const t = try expr_range.textAt(a, syntax.Language.fromPath(path), line_text, @intCast(off - line.min));
    if (t.len == 0) return null;
    return .{ .text = t, .explicit = false };
}
