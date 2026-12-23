//! The selection as Claude Code's `ide` server gives it (#464): the file of
//! the text tab that had the focus last and its primary selection, as VS
//! Code's extension sends it in `selection_changed` and answers
//! `getCurrentSelection` (claudecode.nvim's `PROTOCOL.md`): lines 0-based,
//! characters in UTF-16 code units as VS Code counts them, the end left
//! out. The text of a file the project's `.gitignore` files or Find in
//! Files' exclusions name is left out, as the editor tools leave it out.
const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");
const editor_tools = @import("editor_tools.zig");
const panels = @import("../../ui/panels/__root__.zig");

const Allocator = std.mem.Allocator;
const Buffer = rstd.text.Buffer;

pub const Position = struct { line: u64, character: u64 };

pub const Range = struct { start: Position, end: Position, isEmpty: bool };

/// `selection_changed`'s parameters.
pub const Selected = struct {
    text: []const u8,
    filePath: []const u8,
    fileUrl: []const u8,
    selection: Range,
};

/// What tells one selection from another: its tab, its document, the
/// text's version and its two ends.
pub const Mark = struct {
    tab: panels.Panel.Id,
    doc: usize,
    version: u64,
    cursor: u64,
    mark: u64,
};

/// The mark of the selection `current` would give, cheaply, for telling
/// whether it changed; null without such a tab.
pub fn markOf(fr: *Frame) ?Mark {
    const t = fr.textTab(fr.last_text_tab) orelse return null;
    const d = fr.documents.find(t.expr) orelse return null;
    const sel = d.buf.primarySelection();
    return .{ .tab = t.id, .doc = @intFromPtr(d), .version = d.buf.version, .cursor = sel.cursor, .mark = sel.mark };
}

/// The selection of the text tab that had the focus last, in `arena`; null
/// without one.
pub fn current(fr: *Frame, arena: Allocator) Allocator.Error!?Selected {
    const t = fr.textTab(fr.last_text_tab) orelse return null;
    const d = fr.documents.find(t.expr) orelse return null;
    const buf = &d.buf;
    const sel = buf.primarySelection();
    const r = sel.range();
    const excluded = try editor_tools.isExcluded(fr, arena, t.expr);
    const end = @min(r.max, r.min + editor_tools.max_selected);
    return .{
        .text = if (excluded) "" else try buf.slice(arena, .{ .min = r.min, .max = end }),
        .filePath = t.expr,
        .fileUrl = try rstd.lsp.types.fileUri(arena, t.expr),
        .selection = .{ .start = position(buf, r.min), .end = position(buf, r.max), .isEmpty = sel.isEmpty() },
    };
}

/// `offset` as a line and a column of UTF-16 code units, both 0-based.
pub fn position(buf: *const Buffer, offset: u64) Position {
    const p = buf.pointOf(offset);
    var units: u64 = 0;
    var at = buf.lineStart(p.row);
    const end = at + p.column;
    while (at < end) : (at += 1) {
        const b = buf.byteAt(at);
        // a character's first byte; one past the basic plane takes two
        if (b & 0xc0 != 0x80) units += if (b >= 0xf0) 2 else 1;
    }
    return .{ .line = p.row, .character = units };
}
