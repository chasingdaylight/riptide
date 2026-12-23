//! The standard Zig file's resource names, and a form's icon from the
//! program's resources (`resources.rc` here), on forms made and never shown

const std = @import("std");
const rstd = @import("rstd");
const win32 = rstd.win32.everything;

const riptide_form = @import("riptide_form");

const testing = std.testing;
const Instance = riptide_form.Instance;

test "a path's resource name is the one RIPTIDE writes in resources.rc" {
    var buf: [riptide_form.max_text:0]u16 = undefined;
    try testing.expectEqualSlices(u16, std.unicode.utf8ToUtf16LeStringLiteral("RIPTIDE_IMG_LOGO_1_ICO"), try riptide_form.resourceName(&buf, "img/Logo 1.ico"));
    // one underscore a character, however many bytes it takes
    try testing.expectEqualSlices(u16, std.unicode.utf8ToUtf16LeStringLiteral("RIPTIDE__T__ICO"), try riptide_form.resourceName(&buf, "\u{e9}t\u{1f600}.ico"));
    var long: [riptide_form.max_text]u8 = @splat('a');
    try testing.expectError(error.TextTooLong, riptide_form.resourceName(&buf, &long));
}

fn icon(hwnd: win32.HWND, which: u32) usize {
    return @bitCast(win32.SendMessageW(hwnd, win32.WM_GETICON, which, 0));
}

/// Makes a form of `desc`, hidden, and gives its window to `check`
fn withForm(desc: *const riptide_form.Form, check: *const fn (win32.HWND) anyerror!void) !void {
    const foreground = win32.GetForegroundWindow();
    var controls: [1]?win32.HWND = @splat(null);
    var form: Instance = .{ .desc = desc, .controls = &controls };
    try form.create(win32.GetModuleHandleW(null), win32.SW_HIDE);
    const hwnd = form.hwnd orelse return error.NoWindow;
    defer {
        _ = win32.DestroyWindow(hwnd);
        var msg: win32.MSG = undefined;
        while (win32.PeekMessageW(&msg, null, 0, 0, win32.PM_REMOVE) != 0) {
            if (msg.message != win32.WM_QUIT) _ = win32.DispatchMessageW(&msg);
        }
    }
    try check(hwnd);
    try testing.expectEqual(foreground, win32.GetForegroundWindow());
}

fn hasIcons(hwnd: win32.HWND) !void {
    const big = icon(hwnd, win32.ICON_BIG);
    const small = icon(hwnd, win32.ICON_SMALL);
    try testing.expect(big != 0 and small != 0 and big != small);
    // a DPI change loads them again at its sizes
    const dpi: u32 = 144;
    var rect: win32.RECT = undefined;
    _ = win32.GetWindowRect(hwnd, &rect);
    _ = win32.SendMessageW(hwnd, win32.WM_DPICHANGED, dpi | (dpi << 16), @bitCast(@intFromPtr(&rect)));
    try testing.expect(icon(hwnd, win32.ICON_BIG) != 0);
    try testing.expect(icon(hwnd, win32.ICON_SMALL) != 0);
    var info: win32.ICONINFO = undefined;
    const now: win32.HICON = @ptrFromInt(icon(hwnd, win32.ICON_BIG));
    try testing.expect(win32.GetIconInfo(now, &info) != 0);
    defer _ = win32.DeleteObject(info.hbmColor);
    defer _ = win32.DeleteObject(info.hbmMask);
    var bitmap: win32.BITMAP = undefined;
    try testing.expect(win32.GetObjectW(info.hbmMask, @sizeOf(win32.BITMAP), &bitmap) != 0);
    try testing.expectEqual(win32.GetSystemMetricsForDpi(win32.SM_CXICON, dpi), bitmap.bmWidth);
}

fn hasNone(hwnd: win32.HWND) !void {
    try testing.expectEqual(0, icon(hwnd, win32.ICON_BIG));
    try testing.expectEqual(0, icon(hwnd, win32.ICON_SMALL));
}

test "a form's icon comes from the resource its path names, at the window's DPI" {
    try withForm(&.{ .title = "icon", .icon = "test.ico" }, hasIcons);
}

test "a form without an icon, or whose icon has no resource, has none" {
    try withForm(&.{ .title = "none" }, hasNone);
    try withForm(&.{ .title = "missing", .icon = "missing.ico" }, hasNone);
}
