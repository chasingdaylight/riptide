//! The standard Zig file's resource names, and a form's icon and its
//! pictures' images from the program's resources (`resources.rc` here), and
//! what controls on a page are drawn on, which visual styles color, on forms
//! made and never shown

const std = @import("std");
const rstd = @import("rstd");
const win32 = rstd.win32.everything;

const foreground = @import("foreground.zig");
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
    var controls: [8]?win32.HWND = @splat(null);
    var form: Instance = .{ .desc = desc, .controls = &controls };
    try foreground.leave();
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
    try testing.expect(!foreground.has());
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

fn image(window: ?win32.HWND, kind: win32.GDI_IMAGE_TYPE) usize {
    return @bitCast(win32.SendMessageW(window, win32.STM_GETIMAGE, @backingInt(kind), 0));
}

fn buttonImage(window: ?win32.HWND, kind: win32.GDI_IMAGE_TYPE) usize {
    return @bitCast(win32.SendMessageW(window, win32.BM_GETIMAGE, @backingInt(kind), 0));
}

fn hasPictures(hwnd: win32.HWND) !void {
    const icon_picture = win32.GetDlgItem(hwnd, 1001);
    const bitmap_picture = win32.GetDlgItem(hwnd, 1002);
    const missing = win32.GetDlgItem(hwnd, 1003);
    try testing.expect(image(icon_picture, win32.IMAGE_ICON) != 0);
    try testing.expect(image(bitmap_picture, win32.IMAGE_BITMAP) != 0);
    try testing.expectEqual(0, image(missing, win32.IMAGE_BITMAP));
    // an icon's picture and a bitmap's, by the image's ending
    const style: u32 = @bitCast(win32.GetWindowLongW(icon_picture, win32.GWL_STYLE));
    try testing.expectEqual(@as(u32, @bitCast(win32.SS_ICON)), style & @as(u32, @bitCast(win32.SS_TYPEMASK)));
    // a button shows an image beside its text, or alone, which takes a style
    const alone: u32 = @bitCast(win32.GetWindowLongW(win32.GetDlgItem(hwnd, 1006), win32.GWL_STYLE));
    const beside: u32 = @bitCast(win32.GetWindowLongW(win32.GetDlgItem(hwnd, 1005), win32.GWL_STYLE));
    try testing.expect(alone & @as(u32, win32.BS_BITMAP) != 0 and beside & @as(u32, win32.BS_BITMAP) == 0);
    // a DPI change loads them again at the pictures' new sizes
    const dpi: u32 = 144;
    var rect: win32.RECT = undefined;
    _ = win32.GetWindowRect(hwnd, &rect);
    _ = win32.SendMessageW(hwnd, win32.WM_DPICHANGED, dpi | (dpi << 16), @bitCast(@intFromPtr(&rect)));
    try testing.expect(image(icon_picture, win32.IMAGE_ICON) != 0);
    var info: win32.BITMAP = undefined;
    const handle: ?win32.HGDIOBJ = @ptrFromInt(image(bitmap_picture, win32.IMAGE_BITMAP));
    try testing.expect(win32.GetObjectW(handle, @sizeOf(win32.BITMAP), &info) != 0);
    try testing.expectEqual(win32.MulDiv(40, @intCast(dpi), 96), info.bmWidth);
    // a button's icon is a small icon, its bitmap its own size scaled
    const icon_button = win32.GetDlgItem(hwnd, 1004);
    const bitmap_button = win32.GetDlgItem(hwnd, 1005);
    var icon_info: win32.ICONINFO = undefined;
    const icon_handle: ?win32.HICON = @ptrFromInt(buttonImage(icon_button, win32.IMAGE_ICON));
    try testing.expect(win32.GetIconInfo(icon_handle, &icon_info) != 0);
    defer _ = win32.DeleteObject(icon_info.hbmColor);
    defer _ = win32.DeleteObject(icon_info.hbmMask);
    try testing.expect(win32.GetObjectW(icon_info.hbmMask, @sizeOf(win32.BITMAP), &info) != 0);
    try testing.expectEqual(win32.GetSystemMetricsForDpi(win32.SM_CXSMICON, dpi), info.bmWidth);
    const bitmap_handle: ?win32.HGDIOBJ = @ptrFromInt(buttonImage(bitmap_button, win32.IMAGE_BITMAP));
    try testing.expect(win32.GetObjectW(bitmap_handle, @sizeOf(win32.BITMAP), &info) != 0);
    try testing.expectEqual(win32.MulDiv(16, @intCast(dpi), 96), info.bmWidth);
}

test "a picture and a button show the images their paths name, from the program's resources" {
    try withForm(&.{ .title = "pictures", .controls = &.{
        .{ .kind = .picture, .image = "test.ico", .width = 32, .height = 32 },
        .{ .kind = .picture, .image = "test.bmp", .x = 40, .width = 40, .height = 20 },
        .{ .kind = .picture, .image = "missing.bmp", .x = 90, .width = 16, .height = 16 },
        .{ .kind = .button, .text = "Icon", .image = "test.ico", .y = 50, .width = 80, .height = 26 },
        .{ .kind = .button, .text = "Bitmap", .image = "test.bmp", .x = 90, .y = 50, .width = 80, .height = 26 },
        .{ .kind = .button, .image = "test.bmp", .y = 80, .width = 40, .height = 26 },
    } }, hasPictures);
}

/// The color at `x`, `y` of what `window` paints, on red where it paints nothing
fn painted(window: ?win32.HWND, x: i32, y: i32) win32.COLORREF {
    const screen = win32.GetDC(null);
    defer _ = win32.ReleaseDC(null, screen);
    const memory = win32.CreateCompatibleDC(screen);
    defer _ = win32.DeleteDC(memory);
    const bitmap = win32.CreateCompatibleBitmap(screen, 300, 200);
    defer _ = win32.DeleteObject(bitmap);
    const before = win32.SelectObject(memory, bitmap);
    defer _ = win32.SelectObject(memory, before);
    _ = win32.SetPixel(memory, x, y, win32.COLORREF.red);
    _ = win32.SendMessageW(window, win32.WM_ERASEBKGND, @intFromPtr(memory), 0);
    _ = win32.SendMessageW(window, win32.WM_PRINTCLIENT, @intFromPtr(memory), win32.PRF_CLIENT);
    return win32.GetPixel(memory, x, y);
}

/// The color the form `hwnd` paints beside the tabs of its tab control `tabs`
fn besideTabs(hwnd: win32.HWND, tabs: ?win32.HWND) win32.COLORREF {
    const dc = win32.GetDC(tabs);
    defer _ = win32.ReleaseDC(tabs, dc);
    _ = win32.SendMessageW(hwnd, win32.WM_ERASEBKGND, @intFromPtr(dc), 0);
    return win32.GetDCBrushColor(dc);
}

fn onPage(hwnd: win32.HWND) !void {
    const page = painted(win32.GetDlgItem(hwnd, 1001), 140, 90);
    // a label, a check box, a radio button, a slider and a group box, each
    // where it draws nothing of its own
    for (1002..1007) |id| try testing.expectEqual(page, painted(win32.GetDlgItem(hwnd, @intCast(id)), 75, 16));
    try testing.expectEqual(page, besideTabs(hwnd, win32.GetDlgItem(hwnd, 1008)));
    // on no page, the form's color
    const face: win32.COLORREF = .fromInt(win32.GetSysColor(win32.COLOR_BTNFACE));
    try testing.expectEqual(face, painted(win32.GetDlgItem(hwnd, 1007), 75, 16));
}

test "the controls on a page are drawn on the tab control's color" {
    try withForm(&.{ .title = "page", .width = 300, .height = 220, .controls = &.{
        .{ .kind = .tabs, .width = 280, .height = 180, .pages = &.{"One"} },
        .{ .kind = .label, .text = "a", .x = 10, .y = 30, .width = 80, .height = 20, .tab = 0, .page = 1 },
        .{ .kind = .checkbox, .text = "b", .x = 10, .y = 60, .width = 80, .height = 20, .tab = 0, .page = 1 },
        .{ .kind = .radio, .text = "c", .x = 10, .y = 90, .width = 80, .height = 20, .tab = 0, .page = 1 },
        .{ .kind = .slider, .x = 10, .y = 120, .width = 80, .height = 40, .tab = 0, .page = 1 },
        .{ .kind = .groupbox, .text = "d", .x = 100, .y = 30, .width = 100, .height = 80, .tab = 0, .page = 1 },
        .{ .kind = .label, .text = "e", .y = 190, .width = 80, .height = 20 },
        .{ .kind = .tabs, .x = 205, .y = 30, .width = 70, .height = 80, .pages = &.{"One"}, .tab = 0, .page = 1 },
    } }, onPage);
}
