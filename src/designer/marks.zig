//! Where the marks of a selected control go, in the window's pixels at its
//! DPI: a frame one pixel wide around the control, and its handles drawn
//! clear of it

const geometry = @import("geometry.zig");

const Rect = geometry.Rect;

/// How far the frame stands off the control, and the handles toward the
/// outside, in the window's pixels
const frame_gap = 2;
const handle_out = 3;
/// Half a handle's side, at 96 DPI
const handle_half = 3;

pub const Marks = struct {
    /// The frame's outer edge; the frame is its pixels along the inside
    frame: Rect,
    /// In `geometry.handles`' order
    handles: [geometry.handles.len]Rect,
};

/// The marks of a control at `r`, in form pixels
pub fn of(r: Rect, dpi: u32) Marks {
    const left = geometry.scale(r.x, dpi) - frame_gap;
    const top = geometry.scale(r.y, dpi) - frame_gap;
    const right = geometry.scale(r.x + r.width, dpi) + frame_gap;
    const bottom = geometry.scale(r.y + r.height, dpi) + frame_gap;
    var marks: Marks = .{ .frame = .{ .x = left, .y = top, .width = right - left, .height = bottom - top }, .handles = undefined };
    const half = geometry.scale(handle_half, dpi);
    for (geometry.handles, &marks.handles) |part, *box| {
        const h = geometry.handleRect(r, part);
        const out = outward(part);
        const cx = geometry.scale(h.x + @divTrunc(h.width, 2), dpi) + out[0] * handle_out;
        const cy = geometry.scale(h.y + @divTrunc(h.height, 2), dpi) + out[1] * handle_out;
        box.* = .{ .x = cx - half, .y = cy - half, .width = 2 * half + 1, .height = 2 * half + 1 };
    }
    return marks;
}

/// The four lines of a frame: top, bottom, left, right
pub fn edges(frame: Rect) [4]Rect {
    const f = frame;
    return .{
        .{ .x = f.x, .y = f.y, .width = f.width, .height = 1 },
        .{ .x = f.x, .y = f.y + f.height - 1, .width = f.width, .height = 1 },
        .{ .x = f.x, .y = f.y, .width = 1, .height = f.height },
        .{ .x = f.x + f.width - 1, .y = f.y, .width = 1, .height = f.height },
    };
}

// which way a handle is moved off its place: -1, 0 or 1 across and down
fn outward(part: geometry.Part) [2]i32 {
    return switch (part) {
        .nw => .{ -1, -1 },
        .n => .{ 0, -1 },
        .ne => .{ 1, -1 },
        .e => .{ 1, 0 },
        .se => .{ 1, 1 },
        .s => .{ 0, 1 },
        .sw => .{ -1, 1 },
        .w => .{ -1, 0 },
        .body => .{ 0, 0 },
    };
}
