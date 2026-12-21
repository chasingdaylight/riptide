//! The handles that size the form: on its right edge, its bottom edge and
//! their corner, just outside its client area, where the design surface
//! shows them. Pixels at 96 DPI, from the client area's top left corner.

const geometry = @import("geometry.zig");

const Part = geometry.Part;
const Rect = geometry.Rect;

pub const parts = [_]Part{ .e, .se, .s };

/// The handle `part` of a form of `width` by `height`
pub fn rect(width: i32, height: i32, part: Part) Rect {
    const across = part == .e or part == .se;
    const down = part == .s or part == .se;
    return .{
        .x = if (across) width else @divTrunc(width - geometry.handle, 2),
        .y = if (down) height else @divTrunc(height - geometry.handle, 2),
        .width = geometry.handle,
        .height = geometry.handle,
    };
}

/// The handle at a point, if one is there
pub fn at(width: i32, height: i32, x: i32, y: i32) ?Part {
    for (parts) |part| {
        if (rect(width, height, part).contains(x, y)) return part;
    }
    return null;
}

pub const Size = struct { width: i32, height: i32 };

/// The form's size once the mouse, which took hold of `part` when the form
/// was `start`, has moved by `dx` and `dy`: snapped to the grid, and no
/// smaller than a control may be
pub fn drag(start: Size, part: Part, dx: i32, dy: i32) Size {
    const r = geometry.drag(.{ .x = 0, .y = 0, .width = start.width, .height = start.height }, part, dx, dy);
    return .{ .width = r.width, .height = r.height };
}
