//! The visualizers a watch row can be (#257): the `bitmap` and `color`
//! lenses, each a block of one item several rows high that a view draws
//! in. After the reference's `lens_table` entries with a view and an
//! expansion rule (`src/raddbg/raddbg_core.c`), and its
//! `EV_EXPAND_RULE_INFO_FUNCTION_DEF(bitmap)` and `(color)`
//! (`src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
pub const bitmap = @import("bitmap.zig");
pub const color = @import("color.zig");
pub const lens_args = @import("lens_args.zig");
pub const pixels = @import("pixels.zig");

const Allocator = std.mem.Allocator;
const viz = eval.viz.core;

pub const Kind = enum { bitmap, color };

/// The view of the expansion rule named `rule`, if it has one
/// (`rd_view_ui_rule_from_string`).
pub fn kindOf(rule: []const u8) ?Kind {
    return std.meta.stringToEnum(Kind, rule);
}

fn bitmapInfo(c: *eval.Ctx, a: Allocator, view: *eval.viz.View, filter: []const u8, expr: *eval.core.Expr) eval.core.Error!viz.ExpandInfo {
    _ = .{ c, a, view, filter, expr };
    return .{ .row_count = 8, .single_item = true };
}

fn colorInfo(c: *eval.Ctx, a: Allocator, view: *eval.viz.View, filter: []const u8, expr: *eval.core.Expr) eval.core.Error!viz.ExpandInfo {
    _ = .{ c, a, view, filter, expr };
    return .{ .row_count = 12, .single_item = true };
}

/// The views' expansion rules, pushed to `table`.
pub fn pushRules(a: Allocator, table: *viz.ExpandRuleTable) Allocator.Error!void {
    try table.push(a, .{ .string = bitmap.name, .info = &bitmapInfo });
    try table.push(a, .{ .string = color.name, .info = &colorInfo });
}

/// What one row's view keeps between frames, by the row's key.
pub const Slot = struct {
    key: u64 = 0,
    last_used: u64 = 0,
    bitmap: bitmap.ViewState = .{},
    color: color.ViewState = .{},
};

/// The views' states of a table: a few, the least recently used given up
/// for a new row.
pub const Slots = struct {
    slots: [8]Slot = @splat(.{}),

    /// The state of the row of key `key`, at frame `frame`.
    pub fn get(self: *Slots, key: u64, frame: u64) *Slot {
        var oldest = &self.slots[0];
        for (&self.slots) |*sl| {
            if (sl.key == key and sl.last_used != 0) {
                sl.last_used = frame + 1;
                return sl;
            }
            if (sl.last_used < oldest.last_used) oldest = sl;
        }
        oldest.* = .{ .key = key, .last_used = frame + 1 };
        return oldest;
    }
};

/// The view of `kind` for `e`, filling the box it is built in, `size`
/// big; text for `e` to be given, if the view changed it.
pub fn build(s: *ui.core.State, c: *eval.Ctx, kind: Kind, e: eval.core.Eval, size: ui.core.PointF32, slot: *Slot) ui.core.Error!?[]const u8 {
    _ = try eval.bundles.parentKeyPush(c, e.key);
    defer _ = eval.bundles.parentKeyPop(c);
    switch (kind) {
        .bitmap => try bitmap.build(s, c, e, size, &slot.bitmap),
        .color => return color.build(s, c, e, size, &slot.color),
    }
    return null;
}
