//! Where a form's controls go in its client area as it is resized: an
//! anchored control keeps its distances to its sides, and docked controls
//! take their edges of the room left, in the table's order. The standard
//! files place them the same way.

const kinds = @import("kinds.zig");

pub const Rect = struct { x: i32, y: i32, width: i32, height: i32 };

/// `r`, designed for a client area `dx` narrower and `dy` shorter than it
/// is, as `anchor` keeps it
pub fn anchored(r: Rect, anchor: kinds.Anchor, dx: i32, dy: i32) Rect {
    const s = anchor.sides();
    var out = r;
    out.x, out.width = along(r.x, r.width, s.left, s.right, dx);
    out.y, out.height = along(r.y, r.height, s.top, s.bottom, dy);
    return out;
}

// a place and size along one axis
fn along(at: i32, size: i32, start: bool, end: bool, delta: i32) struct { i32, i32 } {
    if (start and end) return .{ at, @max(size + delta, 0) };
    if (end) return .{ at + delta, size };
    if (start) return .{ at, size };
    return .{ at + @divTrunc(delta, 2), size };
}

/// Where a control designed at `r` goes docked at `dock` in `room`, which
/// gives up that place; `r` itself when it is not docked
pub fn docked(room: *Rect, r: Rect, dock: kinds.Dock) Rect {
    switch (dock) {
        .none => return r,
        .fill => {
            const out = room.*;
            room.width = 0;
            room.height = 0;
            return out;
        },
        .top, .bottom => {
            const h = @min(r.height, room.height);
            const out: Rect = .{ .x = room.x, .y = if (dock == .top) room.y else room.y + room.height - h, .width = room.width, .height = h };
            if (dock == .top) room.y += h;
            room.height -= h;
            return out;
        },
        .left, .right => {
            const w = @min(r.width, room.width);
            const out: Rect = .{ .x = if (dock == .left) room.x else room.x + room.width - w, .y = room.y, .width = w, .height = room.height };
            if (dock == .left) room.x += w;
            room.width -= w;
            return out;
        },
    }
}
