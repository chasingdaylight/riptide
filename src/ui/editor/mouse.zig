//! What the mouse does to an editor's selections: a press puts the
//! cursor, Alt adds one and Shift extends; a drag selects, by words when it
//! began with a double click and by lines with a triple.
//!
//! After `rd_code_slice` (`src/raddbg/raddbg_widgets.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Buffer = text.Buffer;
const Range = text.Range;
const Selection = text.Selection;
const text = rstd.text;

/// The run of name characters, or of others, at `off` on `line`.
pub fn wordAt(line: []const u8, range: Range, off: u64) Range {
    const at: usize = @intCast(off - range.min);
    if (line.len == 0) return .{ .min = off, .max = off };
    const i = @min(at, line.len - 1);
    const kind = classOf(line[i]);
    var lo = i;
    while (lo > 0 and classOf(line[lo - 1]) == kind) lo -= 1;
    var hi = i;
    while (hi < line.len and classOf(line[hi]) == kind) hi += 1;
    return .{ .min = range.min + lo, .max = range.min + hi };
}

fn classOf(c: u8) u2 {
    if (c == ' ' or c == '\t') return 0;
    if (core.charIsScanBoundary(c)) return 1;
    return 2;
}

/// A press puts the primary cursor, or adds one with Alt, or extends the
/// primary selection with Shift; a drag moves the primary cursor, by the
/// unit the drag began with (`drag`).
pub fn select(arena: Allocator, buf: *Buffer, sig: core.Signal, drag: Range, mouse_off: u64) Allocator.Error!void {
    const mods = sig.event_flags;
    const m = core.wm.modifier;
    var list: std.ArrayList(Selection) = .empty;
    var primary = buf.primary;
    if (sig.pressed() and mods & m.alt != 0) {
        try list.appendSlice(arena, buf.selections.items);
        try list.append(arena, .{ .cursor = drag.max, .mark = drag.min });
        primary = list.items.len - 1;
    } else if (sig.pressed() and mods & m.shift != 0) {
        const s = buf.primarySelection();
        try list.append(arena, .{ .cursor = mouse_off, .mark = s.mark });
        primary = 0;
    } else if (sig.pressed()) {
        try list.append(arena, .{ .cursor = drag.max, .mark = drag.min });
        primary = 0;
    } else {
        try list.appendSlice(arena, buf.selections.items);
    }
    const s = &list.items[primary];
    if (!sig.pressed() or mods & m.shift == 0) s.cursor = if (mouse_off < s.mark) drag.min else drag.max;
    s.goal = null;
    buf.closeStep();
    try buf.setSelections(list.items, primary);
}
