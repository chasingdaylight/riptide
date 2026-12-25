//! The debuggee's bytes under the mouse, which every other view that shows
//! them lights: a watch table's cells over the bytes hovered in Memory, and
//! the bytes of a cell hovered in a table (#377). What a frame's views set
//! is what the next one's read. After `RD_RegSlot_VaddrRange` in
//! `rd_set_hover_regs` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const eval = @import("../../debug/eval/__root__.zig");

const Range = eval.core.Range;
const Space = eval.core.Space;
const RichHover = @This();

/// Bytes of a space, and the tab they are hovered in.
pub const Span = struct { space: Space, range: Range, tab: u64 };

now: ?Span = null,
next: ?Span = null,

/// The bytes of `space` another tab than `tab` hovers; none where empty.
pub fn rangeIn(self: *const RichHover, tab: u64, space: Space) Range {
    const h = self.now orelse return .{};
    return if (h.tab == tab or !h.space.eql(space)) .{} else h.range;
}

/// Whether another tab than `tab` hovers a byte of `range` in `space`.
pub fn lights(self: *const RichHover, tab: u64, space: Space, range: Range) bool {
    const h = self.rangeIn(tab, space);
    return @max(h.min, range.min) < @min(h.max, range.max);
}

/// Ends a frame: whether what it hovered changed, so that another is drawn.
pub fn endFrame(self: *RichHover) bool {
    const old = self.now;
    self.now = self.next;
    self.next = null;
    const a = old orelse return self.now != null;
    const b = self.now orelse return true;
    return a.tab != b.tab or !a.space.eql(b.space) or a.range.min != b.range.min or a.range.max != b.range.max;
}
