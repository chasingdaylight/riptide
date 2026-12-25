//! Scrolling the design surface along one axis: how far its view of
//! `content` pixels, `view` of them wide, is scrolled from the start

const std = @import("std");

/// What a scroll bar or the wheel asks for
pub const Command = union(enum) {
    /// By a line or a page, back (negative) or forward
    lines: i32,
    pages: i32,
    start,
    end,
    /// To a position, as the bar's thumb is dragged
    to: i32,
};

/// How far a view may be scrolled
pub fn limit(content: i32, view: i32) i32 {
    return @max(content - view, 0);
}

/// `pos` within what may be scrolled
pub fn clamp(pos: i32, content: i32, view: i32) i32 {
    return std.math.clamp(pos, 0, limit(content, view));
}

/// The position after `command`, a line being `line` pixels
pub fn scrolled(pos: i32, content: i32, view: i32, line: i32, command: Command) i32 {
    const to = switch (command) {
        .lines => |n| pos +| n *| line,
        // a page keeps a line of what was in view
        .pages => |n| pos +| n *| @max(view - line, line),
        .start => 0,
        .end => limit(content, view),
        .to => |p| p,
    };
    return clamp(to, content, view);
}

/// The position that shows at `to` DPI what `pos` showed at `from` DPI,
/// the content having been scaled with it
pub fn rescaled(pos: i32, from: u32, to: u32) i32 {
    if (from == 0) return pos;
    return @intCast(@divTrunc(@as(i64, pos) * to + from / 2, from));
}

/// The position nearest `pos` that shows the pixel at `point`, with
/// `room` pixels beside it where there are, so that what is dragged past
/// the edge of the view stays in it
pub fn reveal(pos: i32, content: i32, view: i32, point: i32, room: i32) i32 {
    var to = pos;
    if (point - room < to) to = point - room;
    if (point + room >= to + view) to = point + room - view + 1;
    return clamp(to, content, view);
}
