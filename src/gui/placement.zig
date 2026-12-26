//! The window's place on the screen, as Windows has it (#895;
//! `ide/window_place.zig` has what is kept, and where it opens again).

const std = @import("std");
const win32 = @import("rstd").win32.everything;
const window_place = @import("../ide/window_place.zig");

const Place = window_place.Place;
const Rect = window_place.Rect;

/// Where `hwnd` is, for the user's file; null where Windows does not say.
pub fn of(hwnd: win32.HWND) ?Place {
    var p = std.mem.zeroInit(win32.WINDOWPLACEMENT, .{ .length = @sizeOf(win32.WINDOWPLACEMENT) });
    if (win32.GetWindowPlacement(hwnd, &p) == 0) return null;
    const minimized = win32.IsIconic(hwnd) != 0;
    const maximized = if (minimized) p.flags.RESTORETOMAXIMIZED == 1 else win32.IsZoomed(hwnd) != 0;
    var r: win32.RECT = undefined;
    if (minimized or maximized) {
        // counted from the room the taskbar leaves, not from the screen
        r = p.rcNormalPosition;
        if (infoOf(win32.MonitorFromWindow(hwnd, win32.MONITOR_DEFAULTTONEAREST))) |info| {
            const dx = info.rcWork.left - info.rcMonitor.left;
            const dy = info.rcWork.top - info.rcMonitor.top;
            r = .{ .left = r.left + dx, .top = r.top + dy, .right = r.right + dx, .bottom = r.bottom + dy };
        }
    } else if (win32.GetWindowRect(hwnd, &r) == 0) return null;
    return .{ .rect = rectOf(r), .maximized = maximized, .dpi = win32.GetDpiForWindow(hwnd) };
}

fn rectOf(r: win32.RECT) Rect {
    return .{ .left = r.left, .top = r.top, .right = r.right, .bottom = r.bottom };
}

fn infoOf(monitor: ?win32.HMONITOR) ?win32.MONITORINFO {
    var info = std.mem.zeroInit(win32.MONITORINFO, .{ .cbSize = @sizeOf(win32.MONITORINFO) });
    return if (win32.GetMonitorInfoW(monitor, &info) != 0) info else null;
}

const Displays = struct {
    list: [16]window_place.Display = undefined,
    n: usize = 0,
};

fn add(monitor: ?win32.HMONITOR, _: ?win32.HDC, _: ?*win32.RECT, data: win32.LPARAM) callconv(.winapi) win32.BOOL {
    const d: *Displays = @ptrFromInt(@as(usize, @bitCast(data)));
    const info = infoOf(monitor) orelse return 1;
    if (d.n == d.list.len) return 0;
    var x: u32 = 96;
    var y: u32 = 96;
    _ = win32.GetDpiForMonitor(monitor, win32.MDT_EFFECTIVE_DPI, &x, &y);
    d.list[d.n] = .{ .room = rectOf(info.rcWork), .dpi = x };
    d.n += 1;
    return 1;
}

pub const Opening = struct {
    /// For `CreateWindowExW`.
    x: i32 = win32.CW_USEDEFAULT,
    y: i32 = win32.CW_USEDEFAULT,
    width: i32 = 1280,
    height: i32 = 800,
    show: win32.SHOW_WINDOW_CMD = win32.SW_SHOWDEFAULT,
};

/// How a window of `class` that was at `kept` opens now. What the program
/// was started with goes first, and a window like it that lies there
/// already is not covered whole.
pub fn opening(class: [*:0]const u16, kept: ?Place) Opening {
    const place = kept orelse return .{};
    var start = std.mem.zeroInit(win32.STARTUPINFOW, .{ .cb = @sizeOf(win32.STARTUPINFOW) });
    win32.GetStartupInfoW(&start);
    if (start.dwFlags.USEPOSITION == 1 or start.dwFlags.USESIZE == 1) return .{};
    var all: Displays = .{};
    _ = win32.EnumDisplayMonitors(null, null, add, @bitCast(@intFromPtr(&all)));
    var r = window_place.fit(place, all.list[0..all.n]) orelse return .{};
    for (0..8) |_| {
        if (!taken(class, r)) break;
        const step: i32 = @intCast(@divFloor(32 * place.dpi, 96));
        r = window_place.fit(.{ .rect = .{ .left = r.left + step, .top = r.top + step, .right = r.right + step, .bottom = r.bottom + step } }, all.list[0..all.n]) orelse break;
    }
    var out: Opening = .{ .x = r.left, .y = r.top, .width = r.width(), .height = r.height() };
    const asked: u32 = if (start.dwFlags.USESHOWWINDOW == 1) start.wShowWindow else 1;
    if (place.maximized and asked == 1) out.show = win32.SW_SHOWMAXIMIZED;
    return out;
}

fn taken(class: [*:0]const u16, r: Rect) bool {
    var hwnd: ?win32.HWND = null;
    while (true) {
        hwnd = win32.FindWindowExW(null, hwnd, class, null);
        const h = hwnd orelse return false;
        var there: win32.RECT = undefined;
        if (win32.IsZoomed(h) == 0 and win32.GetWindowRect(h, &there) != 0 and std.meta.eql(rectOf(there), r)) return true;
    }
}
