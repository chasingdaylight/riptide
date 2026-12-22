//! The design surface's scroll bars: the surface scrolls when the form is
//! larger than it, and follows a drag past its edges (`src/designer/scroll.zig`)

const Host = @import("Host.zig");
const geometry = @import("../designer/geometry.zig");
const scrolling = @import("../designer/scroll.zig");
const win32 = @import("rstd").win32.everything;

/// A surface's scrolling
pub const State = struct {
    /// How far the surface is scrolled, in its pixels
    x: i32 = 0,
    y: i32 = 0,
    /// The size of what it shows, in its pixels
    width: i32 = 0,
    height: i32 = 0,
    // set while the bars are set, which may size the surface again
    setting: bool = false,
    // the last point a drag was followed to, on the screen
    last: ?win32.POINT = null,
};

const line = 20;
const wheel_lines = 3;

/// Sets the bars for content of `w` by `h` of the surface's pixels, keeping
/// the view within it. Returns whether the view moved.
pub fn update(host: *Host, w: i32, h: i32) bool {
    const s = &host.scroll;
    if (s.setting) return false;
    s.setting = true;
    defer s.setting = false;
    s.width = w;
    s.height = h;
    const was: win32.POINT = .{ .x = s.x, .y = s.y };
    // a bar shown or hidden changes the room for the other
    for (0..3) |_| {
        const view = room(host);
        s.x = scrolling.clamp(s.x, s.width, view.x);
        s.y = scrolling.clamp(s.y, s.height, view.y);
        setBar(host, win32.SB_HORZ, s.x, s.width, view.x);
        setBar(host, win32.SB_VERT, s.y, s.height, view.y);
        const now = room(host);
        if (now.x == view.x and now.y == view.y) break;
    }
    return s.x != was.x or s.y != was.y;
}

// the surface's client area, which the bars take room from
fn room(host: *const Host) win32.POINT {
    var area: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
    _ = win32.GetClientRect(host.surface, &area);
    return .{ .x = area.right, .y = area.bottom };
}

fn setBar(host: *const Host, bar: win32.SCROLLBAR_CONSTANTS, pos: i32, content: i32, view: i32) void {
    var info: win32.SCROLLINFO = .{
        .cbSize = @sizeOf(win32.SCROLLINFO),
        .fMask = .{ .RANGE = 1, .PAGE = 1, .POS = 1 },
        .nMin = 0,
        .nMax = @max(content - 1, 0),
        .nPage = @intCast(@max(view, 0)),
        .nPos = pos,
        .nTrackPos = 0,
    };
    _ = win32.SetScrollInfo(host.surface, bar, &info, 1);
}

/// Scrolls as a bar's `WM_HSCROLL` or `WM_VSCROLL` says. Returns whether the view moved.
pub fn onBar(host: *Host, vertical: bool, wparam: win32.WPARAM) bool {
    const code: u16 = @truncate(wparam);
    const command: scrolling.Command = switch (code) {
        @backingInt(win32.SB_LINEUP) => .{ .lines = -1 },
        @backingInt(win32.SB_LINEDOWN) => .{ .lines = 1 },
        @backingInt(win32.SB_PAGEUP) => .{ .pages = -1 },
        @backingInt(win32.SB_PAGEDOWN) => .{ .pages = 1 },
        @backingInt(win32.SB_TOP) => .start,
        @backingInt(win32.SB_BOTTOM) => .end,
        @backingInt(win32.SB_THUMBTRACK), @backingInt(win32.SB_THUMBPOSITION) => .{ .to = track(host, vertical) },
        else => return false,
    };
    return go(host, vertical, command);
}

// where the bar's thumb is being dragged to
fn track(host: *const Host, vertical: bool) i32 {
    var info: win32.SCROLLINFO = .{ .cbSize = @sizeOf(win32.SCROLLINFO), .fMask = .{ .TRACKPOS = 1 }, .nMin = 0, .nMax = 0, .nPage = 0, .nPos = 0, .nTrackPos = 0 };
    _ = win32.GetScrollInfo(host.surface, if (vertical) win32.SB_VERT else win32.SB_HORZ, &info);
    return info.nTrackPos;
}

/// Scrolls as the wheel's `WM_MOUSEWHEEL` (or with Shift, or `WM_MOUSEHWHEEL`,
/// across) says. Returns whether the view moved.
pub fn onWheel(host: *Host, across: bool, wparam: win32.WPARAM) bool {
    const delta: i16 = @bitCast(@as(u16, @truncate(wparam >> 16)));
    // the wheel turned away from the user scrolls down; tilted right scrolls right
    const notches = @divTrunc(@as(i32, delta) * wheel_lines, @as(i32, win32.WHEEL_DELTA));
    return go(host, !across, .{ .lines = if (across) notches else -notches });
}

fn go(host: *Host, vertical: bool, command: scrolling.Command) bool {
    const s = &host.scroll;
    const view = room(host);
    const pos = if (vertical) &s.y else &s.x;
    const to = scrolling.scrolled(pos.*, if (vertical) s.height else s.width, if (vertical) view.y else view.x, host.scale(line), command);
    if (to == pos.*) return false;
    pos.* = to;
    setBar(host, if (vertical) win32.SB_VERT else win32.SB_HORZ, to, if (vertical) s.height else s.width, if (vertical) view.y else view.x);
    return true;
}

/// Brings the point `p` of the surface's view into it, as a drag reaches
/// past an edge. A move that Windows makes up as the view moves under the
/// mouse, at the same place on the screen, scrolls no further. Returns
/// whether the view moved.
pub fn follow(host: *Host, p: win32.POINT) bool {
    const s = &host.scroll;
    var screen = p;
    _ = win32.ClientToScreen(host.surface, &screen);
    if (s.last) |l| {
        if (l.x == screen.x and l.y == screen.y) return false;
    }
    s.last = screen;
    const view = room(host);
    const margin = host.scale(geometry.handle);
    const to_x = scrolling.reveal(s.x, s.width, view.x, p.x + s.x, margin);
    const to_y = scrolling.reveal(s.y, s.height, view.y, p.y + s.y, margin);
    if (to_x == s.x and to_y == s.y) return false;
    s.x = to_x;
    s.y = to_y;
    setBar(host, win32.SB_HORZ, s.x, s.width, view.x);
    setBar(host, win32.SB_VERT, s.y, s.height, view.y);
    return true;
}
