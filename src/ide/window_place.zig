//! Where the window was when it closed (#895), the user file's `window_place`:
//! its place and size on the screen, whether it was maximized, and the DPI
//! of the display it was on; and where it opens on the displays there are
//! at the next start, as one may be gone or have another size or DPI. The
//! RAD Debugger keeps the same of its windows in its user file (`rd_window_frame`,
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools).

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;

pub const name = "window_place";

/// In pixels of the screen, over all displays.
pub const Rect = struct {
    left: i32 = 0,
    top: i32 = 0,
    right: i32 = 0,
    bottom: i32 = 0,

    pub fn width(r: Rect) i32 {
        return r.right -| r.left;
    }

    pub fn height(r: Rect) i32 {
        return r.bottom -| r.top;
    }

    fn overlap(a: Rect, b: Rect) Rect {
        const r: Rect = .{ .left = @max(a.left, b.left), .top = @max(a.top, b.top), .right = @min(a.right, b.right), .bottom = @min(a.bottom, b.bottom) };
        return if (r.right > r.left and r.bottom > r.top) r else .{};
    }

    fn area(r: Rect) i64 {
        return @as(i64, r.width()) * r.height();
    }
};

pub const Place = struct {
    /// Where it is when not maximized.
    rect: Rect,
    maximized: bool = false,
    dpi: u32 = 96,
};

/// A display, the room its taskbar leaves.
pub const Display = struct { room: Rect, dpi: u32 = 96 };

/// The place in the user file's `text`; null for none, or none that makes
/// sense.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!?Place {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    var it = parsed.root.first;
    while (it) |n| : (it = n.next) {
        if (!std.mem.eql(u8, n.string, name)) continue;
        const left = try number(arena, n, "left") orelse return null;
        const top = try number(arena, n, "top") orelse return null;
        const width = try number(arena, n, "width") orelse return null;
        const height = try number(arena, n, "height") orelse return null;
        const dpi = try number(arena, n, "dpi") orelse 96;
        const max = 1 << 20;
        if (@abs(left) > max or @abs(top) > max or width < 1 or width > max or height < 1 or height > max or dpi < 48 or dpi > 1920) return null;
        const maximized = if (try settings_text.value(arena, n, "maximized")) |v| settings_text.flag(v) orelse false else false;
        return .{ .rect = .{ .left = left, .top = top, .right = left + width, .bottom = top + height }, .maximized = maximized, .dpi = @intCast(dpi) };
    }
    return null;
}

fn number(arena: Allocator, n: *const metadesk.Node, field: []const u8) Allocator.Error!?i32 {
    const v = try settings_text.value(arena, n, field) orelse return null;
    return std.fmt.parseInt(i32, v, 10) catch null;
}

/// `place` as config text; none for none.
pub fn write(gpa: Allocator, place: ?Place) Allocator.Error![]u8 {
    const p = place orelse return gpa.dupe(u8, "");
    // quoted, as a bare minus is no part of a number there
    return gpa.print("{s}: {{ left: \"{d}\", top: \"{d}\", width: \"{d}\", height: \"{d}\", dpi: \"{d}\", maximized: {d} }}\n", .{ name, p.rect.left, p.rect.top, p.rect.width(), p.rect.height(), p.dpi, @intFromBool(p.maximized) });
}

/// How much of the title bar must be in reach of the mouse, at 96 DPI.
const title_height = 30;
const title_width = 120;

/// Where a window that was at `place` opens on `displays`;
/// null where none are known. It stays where it was while its title
/// bar can be reached there, also over two displays; else it goes to the
/// display nearest to it, whole. At another DPI it is as large to the eye
/// as it was.
pub fn fit(place: Place, displays: []const Display) ?Rect {
    if (displays.len == 0) return null;
    const on = &displays[nearest(place.rect, displays)];
    var r = place.rect;
    if (on.dpi != place.dpi) {
        r.right = r.left + scaled(r.width(), on.dpi, place.dpi);
        r.bottom = r.top + scaled(r.height(), on.dpi, place.dpi);
    }
    if (reachable(r, displays) and !beyond(r, displays)) return r;
    const w = @min(r.width(), on.room.width());
    const h = @min(r.height(), on.room.height());
    const left = std.math.clamp(r.left, on.room.left, on.room.right - w);
    const top = std.math.clamp(r.top, on.room.top, on.room.bottom - h);
    return .{ .left = left, .top = top, .right = left + w, .bottom = top + h };
}

fn scaled(n: i32, dpi: u32, from: u32) i32 {
    return @intCast(@divFloor(@as(i64, n) * dpi + from / 2, from));
}

/// The display that has most of `r`; where none has any, the closest.
fn nearest(r: Rect, displays: []const Display) usize {
    var best: usize = 0;
    var most: i64 = 0;
    for (displays, 0..) |d, i| {
        const a = r.overlap(d.room).area();
        if (a > most) {
            most = a;
            best = i;
        }
    }
    if (most > 0) return best;
    var least: i64 = std.math.maxInt(i64);
    for (displays, 0..) |d, i| {
        const dx: i64 = @max(d.room.left - r.right, r.left - d.room.right, 0);
        const dy: i64 = @max(d.room.top - r.bottom, r.top - d.room.bottom, 0);
        if (dx * dx + dy * dy < least) {
            least = dx * dx + dy * dy;
            best = i;
        }
    }
    return best;
}

fn reachable(r: Rect, displays: []const Display) bool {
    for (displays) |d| {
        const title: Rect = .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.top + scaled(title_height, d.dpi, 96) };
        const seen = title.overlap(d.room);
        if (seen.width() >= @min(r.width(), scaled(title_width, d.dpi, 96)) and seen.height() * 2 >= title.height()) return true;
    }
    return false;
}

/// Whether `r` is larger than all displays together, as on one that has
/// fewer pixels now. The frame's edges, which are not seen, may stand out.
fn beyond(r: Rect, displays: []const Display) bool {
    var all = displays[0].room;
    var dpi: u32 = 96;
    for (displays) |d| {
        all = .{ .left = @min(all.left, d.room.left), .top = @min(all.top, d.room.top), .right = @max(all.right, d.room.right), .bottom = @max(all.bottom, d.room.bottom) };
        dpi = @max(dpi, d.dpi);
    }
    const edges = scaled(20, dpi, 96);
    return r.width() > all.width() + edges or r.height() > all.height() + edges;
}
