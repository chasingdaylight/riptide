//! What an editor marks beside its lines' numbers besides notes and folds:
//! a dot where a line has characters outside plain ASCII or invisible
//! ones, and the lines changed against the text as it was saved and as it
//! was opened, with marks where lines were taken out.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Box = core.Box;
const Bucket = rstd.rgl.drawlist.Bucket;
const RGBA = core.RGBAf32;
const State = core.State;
const fnt = rstd.rgl.font.cache;
const text = rstd.text;
const LineState = text.Snapshot.LineState;
const Unusual = text.unusual.Mark;

/// A line number's marks, each in its color; none for null.
pub const Marks = struct {
    dot: ?RGBA = null,
    /// A bar at the margin's right edge: the line changed.
    bar: ?RGBA = null,
    /// Lines were taken out just above the line, or below it.
    deleted_above: ?RGBA = null,
    deleted_below: ?RGBA = null,

    pub fn any(self: Marks) bool {
        return self.dot != null or self.bar != null or self.deleted_above != null or self.deleted_below != null;
    }
};

pub const Colors = struct {
    /// By `text.unusual.Kind`.
    unusual: [3]RGBA,
    /// Changes not saved.
    unsaved: RGBA,
    /// Changes saved since the file was opened.
    saved: RGBA,
};

fn textColor(ui: *State, tag: []const u8) Allocator.Error!RGBA {
    _ = try ui.pushTag(tag);
    defer _ = ui.popTag();
    return ui.colorFromName("text");
}

/// The theme's colors: its bad text for invisible characters and bytes
/// that are not UTF-8, its neutral text for other unusual characters and
/// changes not saved, its good text for changes saved.
pub fn colors(ui: *State) Allocator.Error!Colors {
    const bad = try textColor(ui, "bad");
    const neutral = try textColor(ui, "neutral");
    return .{ .unusual = .{ bad, bad, neutral }, .unsaved = neutral, .saved = try textColor(ui, "good") };
}

/// The kind among `marks` that comes first: invisible, then invalid.
fn mostUnusual(marks: []const Unusual) text.unusual.Kind {
    var out: text.unusual.Kind = .other;
    for (marks) |m| if (@backingInt(m.kind) < @backingInt(out)) {
        out = m.kind;
    };
    return out;
}

/// The marks of a line with the unusual characters `unusual`, which
/// differs from the saved text as `unsaved` says and from the opened text
/// as `saved` says.
pub fn of(c: *const Colors, unusual: []const Unusual, unsaved: LineState, saved: LineState) Marks {
    const pick = struct {
        fn f(cs: *const Colors, now: bool, then: bool) ?RGBA {
            return if (now) cs.unsaved else if (then) cs.saved else null;
        }
    }.f;
    return .{
        .dot = if (unusual.len != 0) c.unusual[@backingInt(mostUnusual(unusual))] else null,
        .bar = pick(c, unsaved.changed, saved.changed),
        .deleted_above = pick(c, unsaved.deleted_above, saved.deleted_above),
        .deleted_below = pick(c, unsaved.deleted_below, saved.deleted_below),
    };
}

/// The marks of a line number's box, at its right.
pub fn draw(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const m: *const Marks = @ptrCast(@alignCast(user_data orelse return));
    const r = box.rect;
    const h = r.max.y - r.min.y;
    const w = @max(2, @floor(h * 0.15));
    // left of the margin's border
    const right = r.max.x - 1;
    if (m.dot) |color| {
        const size = @max(4, @floor(h * 0.3));
        const x = right - w - size - @floor(size * 0.5);
        const y = @floor((r.min.y + r.max.y - size) / 2);
        _ = try bucket.rect(arena, .{ .min = .{ .x = x, .y = y }, .max = .{ .x = x + size, .y = y + size } }, color, size / 2, 0, 1);
    }
    if (m.bar) |color| _ = try bucket.rect(arena, .{ .min = .{ .x = right - w, .y = r.min.y }, .max = .{ .x = right, .y = r.max.y } }, color, 0, 0, 1);
    // a tick across the line between the lines left
    for ([_]?RGBA{ m.deleted_above, m.deleted_below }, [_]f32{ r.min.y, r.max.y }) |c, y| if (c) |color| {
        _ = try bucket.rect(arena, .{ .min = .{ .x = right - w * 4, .y = y - w }, .max = .{ .x = right, .y = y + w } }, color, w, 0, 1);
    };
}
