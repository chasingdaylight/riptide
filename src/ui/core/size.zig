//! A box's preferred size on an axis, and scroll positions as an index and
//! an offset from it.
//!
//! After `UI_SizeKind`, `UI_Size`, `ui_size` and its macros, `UI_ScrollPt`,
//! `UI_ScrollPt2`, `ui_scroll_pt`, `ui_scroll_pt_target_idx` and
//! `ui_scroll_pt_clamp_idx` (`src/ui/ui_core.h`, `ui_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const base = @import("base.zig");

/// `UI_SizeKind`; a box without a preferred size (a fixed one) has none.
pub const SizeKind = enum {
    /// A preferred number of pixels.
    pixels,
    /// The box's text, laid out, plus a padding.
    text_content,
    /// A fraction of the nearest ancestor of known size.
    parent_pct,
    /// The children's sizes added (on the layout axis) or their largest.
    children_sum,
};

/// `UI_Size`. `strictness` is how much of the size a box keeps when its
/// parent is too small: 1 all of it, 0 none.
pub const Size = struct {
    kind: SizeKind,
    value: f32 = 0,
    strictness: f32 = 0,

    /// `ui_size`
    pub fn make(kind: SizeKind, value: f32, strictness: f32) Size {
        return .{ .kind = kind, .value = value, .strictness = strictness };
    }

    /// `ui_px`
    pub fn px(value: f32, strictness: f32) Size {
        return .{ .kind = .pixels, .value = value, .strictness = strictness };
    }

    /// `ui_em`, with the font size given (the reference reads the top of
    /// the font size stack; `State.em` does that).
    pub fn em(value: f32, font_size: f32, strictness: f32) Size {
        return px(value * font_size, strictness);
    }

    /// `ui_text_dim`
    pub fn textDim(padding: f32, strictness: f32) Size {
        return .{ .kind = .text_content, .value = padding, .strictness = strictness };
    }

    /// `ui_pct`
    pub fn pct(value: f32, strictness: f32) Size {
        return .{ .kind = .parent_pct, .value = value, .strictness = strictness };
    }

    /// `ui_children_sum`
    pub fn childrenSum(strictness: f32) Size {
        return .{ .kind = .children_sum, .strictness = strictness };
    }
};

/// `UI_ScrollPt`: `off` items past item `idx`.
pub const ScrollPt = struct {
    idx: i64 = 0,
    off: f32 = 0,

    /// `ui_scroll_pt`
    pub fn make(idx: i64, off: f32) ScrollPt {
        return .{ .idx = idx, .off = off };
    }

    /// The same point as an offset from `idx` (`ui_scroll_pt_target_idx`).
    pub fn targetIdx(self: *ScrollPt, idx: i64) void {
        const whole: i64 = @intFromFloat(self.off);
        self.off = @rem(self.off, 1) + @as(f32, @floatFromInt(self.idx + whole - idx));
        self.idx = idx;
    }

    /// Moves to `range.min` when the index is outside `range`
    /// (`ui_scroll_pt_clamp_idx`).
    pub fn clampIdx(self: *ScrollPt, range: base.RangeI64) void {
        if (self.idx < range.min or range.max < self.idx) self.targetIdx(range.min);
    }

    /// Moves the offset toward the index by `rate` of the way, as the
    /// reference animates a view's scroll position each frame
    /// (`rd_window_frame`). Returns whether it still moves.
    pub fn settle(self: *ScrollPt, rate: f32) bool {
        self.off -= self.off * rate;
        if (@abs(self.off) >= 0.01) return true;
        self.off = 0;
        return false;
    }
};

/// `UI_ScrollPt2`
pub const ScrollPt2 = struct {
    x: ScrollPt = .{},
    y: ScrollPt = .{},

    pub fn axis(self: *ScrollPt2, a: base.Axis2) *ScrollPt {
        return switch (a) {
            .x => &self.x,
            .y => &self.y,
        };
    }
};
