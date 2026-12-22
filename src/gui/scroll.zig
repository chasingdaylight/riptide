//! The design surface's scroll bars: the surface scrolls when the form is
//! larger than it, and follows a drag past its edges (`src/designer/scroll.zig`)

const App = @import("App.zig");
const geometry = @import("../designer/geometry.zig");
const scrolling = @import("../designer/scroll.zig");
const win32 = @import("rstd").win32.everything;

const app = &App.app;

/// How far the surface is scrolled, in its pixels
pub var x: i32 = 0;
pub var y: i32 = 0;
/// The size of what it shows, in its pixels
var width: i32 = 0;
var height: i32 = 0;
// set while the bars are set, which may size the surface again
var setting = false;
// the last point a drag was followed to, on the screen
var last: ?win32.POINT = null;

const line = 20;
const wheel_lines = 3;

/// Sets the bars for content of `w` by `h` of the surface's pixels, keeping
/// the view within it. Returns whether the view moved.
pub fn update(w: i32, h: i32) bool {
    if (setting) return false;
    setting = true;
    defer setting = false;
    width = w;
    height = h;
    const was: win32.POINT = .{ .x = x, .y = y };
    // a bar shown or hidden changes the room for the other
    for (0..3) |_| {
        const view = room();
        x = scrolling.clamp(x, width, view.x);
        y = scrolling.clamp(y, height, view.y);
        setBar(win32.SB_HORZ, x, width, view.x);
        setBar(win32.SB_VERT, y, height, view.y);
        const now = room();
        if (now.x == view.x and now.y == view.y) break;
    }
    return x != was.x or y != was.y;
}

// the surface's client area, which the bars take room from
fn room() win32.POINT {
    var area: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
    _ = win32.GetClientRect(app.surface, &area);
    return .{ .x = area.right, .y = area.bottom };
}

fn setBar(bar: win32.SCROLLBAR_CONSTANTS, pos: i32, content: i32, view: i32) void {
    var info: win32.SCROLLINFO = .{
        .cbSize = @sizeOf(win32.SCROLLINFO),
        .fMask = .{ .RANGE = 1, .PAGE = 1, .POS = 1 },
        .nMin = 0,
        .nMax = @max(content - 1, 0),
        .nPage = @intCast(@max(view, 0)),
        .nPos = pos,
        .nTrackPos = 0,
    };
    _ = win32.SetScrollInfo(app.surface, bar, &info, 1);
}

/// Scrolls as a bar's `WM_HSCROLL` or `WM_VSCROLL` says. Returns whether the view moved.
pub fn onBar(vertical: bool, wparam: win32.WPARAM) bool {
    const code: u16 = @truncate(wparam);
    const command: scrolling.Command = switch (code) {
        @backingInt(win32.SB_LINEUP) => .{ .lines = -1 },
        @backingInt(win32.SB_LINEDOWN) => .{ .lines = 1 },
        @backingInt(win32.SB_PAGEUP) => .{ .pages = -1 },
        @backingInt(win32.SB_PAGEDOWN) => .{ .pages = 1 },
        @backingInt(win32.SB_TOP) => .start,
        @backingInt(win32.SB_BOTTOM) => .end,
        @backingInt(win32.SB_THUMBTRACK), @backingInt(win32.SB_THUMBPOSITION) => .{ .to = track(vertical) },
        else => return false,
    };
    return go(vertical, command);
}

// where the bar's thumb is being dragged to
fn track(vertical: bool) i32 {
    var info: win32.SCROLLINFO = .{ .cbSize = @sizeOf(win32.SCROLLINFO), .fMask = .{ .TRACKPOS = 1 }, .nMin = 0, .nMax = 0, .nPage = 0, .nPos = 0, .nTrackPos = 0 };
    _ = win32.GetScrollInfo(app.surface, if (vertical) win32.SB_VERT else win32.SB_HORZ, &info);
    return info.nTrackPos;
}

/// Scrolls as the wheel's `WM_MOUSEWHEEL` (or with Shift, or `WM_MOUSEHWHEEL`,
/// across) says. Returns whether the view moved.
pub fn onWheel(across: bool, wparam: win32.WPARAM) bool {
    const delta: i16 = @bitCast(@as(u16, @truncate(wparam >> 16)));
    // the wheel turned away from the user scrolls down; tilted right scrolls right
    const notches = @divTrunc(@as(i32, delta) * wheel_lines, @as(i32, win32.WHEEL_DELTA));
    return go(!across, .{ .lines = if (across) notches else -notches });
}

fn go(vertical: bool, command: scrolling.Command) bool {
    const view = room();
    const pos = if (vertical) &y else &x;
    const to = scrolling.scrolled(pos.*, if (vertical) height else width, if (vertical) view.y else view.x, app.scale(line), command);
    if (to == pos.*) return false;
    pos.* = to;
    setBar(if (vertical) win32.SB_VERT else win32.SB_HORZ, to, if (vertical) height else width, if (vertical) view.y else view.x);
    return true;
}

/// Brings the point `p` of the surface's view into it, as a drag reaches
/// past an edge. A move that Windows makes up as the view moves under the
/// mouse, at the same place on the screen, scrolls no further. Returns
/// whether the view moved.
pub fn follow(p: win32.POINT) bool {
    var screen = p;
    _ = win32.ClientToScreen(app.surface, &screen);
    if (last) |l| {
        if (l.x == screen.x and l.y == screen.y) return false;
    }
    last = screen;
    const view = room();
    const margin = app.scale(geometry.handle);
    const to_x = scrolling.reveal(x, width, view.x, p.x + x, margin);
    const to_y = scrolling.reveal(y, height, view.y, p.y + y, margin);
    if (to_x == x and to_y == y) return false;
    x = to_x;
    y = to_y;
    setBar(win32.SB_HORZ, x, width, view.x);
    setBar(win32.SB_VERT, y, height, view.y);
    return true;
}
