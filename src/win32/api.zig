//! What RIPTIDE's window uses of Win32. Written by hand from the Windows
//! headers; a fuller set of bindings is docs/design.md's open question.

const std = @import("std");

pub const L = std.unicode.utf8ToUtf16LeStringLiteral;

pub const HWND = *opaque {};
pub const HINSTANCE = *opaque {};
pub const HMENU = *opaque {};
pub const HDC = *opaque {};
pub const HGDIOBJ = *opaque {};
pub const HICON = *opaque {};
pub const HCURSOR = *opaque {};
pub const HBRUSH = HGDIOBJ;
pub const HFONT = HGDIOBJ;
pub const HPEN = HGDIOBJ;

/// The name of a resource: a string, or an integer in a pointer's place
pub const Resource = [*:0]align(1) const u16;

pub const WPARAM = usize;
pub const LPARAM = isize;
pub const LRESULT = isize;
pub const BOOL = c_int;
pub const WNDPROC = *const fn (HWND, c_uint, WPARAM, LPARAM) callconv(.winapi) LRESULT;
pub const SUBCLASSPROC = *const fn (HWND, c_uint, WPARAM, LPARAM, usize, usize) callconv(.winapi) LRESULT;

pub const RECT = extern struct { left: c_int = 0, top: c_int = 0, right: c_int = 0, bottom: c_int = 0 };
pub const POINT = extern struct { x: c_int = 0, y: c_int = 0 };
pub const MSG = extern struct { hwnd: ?HWND, message: c_uint, wParam: WPARAM, lParam: LPARAM, time: u32, pt: POINT };
pub const PAINTSTRUCT = extern struct {
    hdc: ?HDC,
    fErase: BOOL,
    rcPaint: RECT,
    fRestore: BOOL,
    fIncUpdate: BOOL,
    rgbReserved: [32]u8,
};
pub const WNDCLASSEXW = extern struct {
    cbSize: c_uint = @sizeOf(WNDCLASSEXW),
    style: c_uint = 0,
    lpfnWndProc: WNDPROC,
    cbClsExtra: c_int = 0,
    cbWndExtra: c_int = 0,
    hInstance: ?HINSTANCE,
    hIcon: ?HICON = null,
    hCursor: ?HCURSOR = null,
    hbrBackground: ?HBRUSH = null,
    lpszMenuName: ?[*:0]const u16 = null,
    lpszClassName: [*:0]const u16,
    hIconSm: ?HICON = null,
};
pub const OPENFILENAMEW = extern struct {
    lStructSize: u32 = @sizeOf(OPENFILENAMEW),
    hwndOwner: ?HWND = null,
    hInstance: ?HINSTANCE = null,
    lpstrFilter: ?[*:0]const u16 = null,
    lpstrCustomFilter: ?[*:0]u16 = null,
    nMaxCustFilter: u32 = 0,
    nFilterIndex: u32 = 0,
    lpstrFile: [*:0]u16,
    nMaxFile: u32,
    lpstrFileTitle: ?[*:0]u16 = null,
    nMaxFileTitle: u32 = 0,
    lpstrInitialDir: ?[*:0]const u16 = null,
    lpstrTitle: ?[*:0]const u16 = null,
    Flags: u32 = 0,
    nFileOffset: u16 = 0,
    nFileExtension: u16 = 0,
    lpstrDefExt: ?[*:0]const u16 = null,
    lCustData: LPARAM = 0,
    lpfnHook: ?*const anyopaque = null,
    lpTemplateName: ?[*:0]const u16 = null,
    pvReserved: ?*anyopaque = null,
    dwReserved: u32 = 0,
    FlagsEx: u32 = 0,
};

pub const WS_OVERLAPPEDWINDOW: u32 = 0x00cf0000;
pub const WS_CHILD: u32 = 0x40000000;
pub const WS_VISIBLE: u32 = 0x10000000;
pub const WS_CLIPCHILDREN: u32 = 0x02000000;
pub const WS_CLIPSIBLINGS: u32 = 0x04000000;
pub const WS_TABSTOP: u32 = 0x00010000;
pub const WS_VSCROLL: u32 = 0x00200000;
pub const WS_EX_CLIENTEDGE: u32 = 0x00000200;
pub const WS_EX_CONTROLPARENT: u32 = 0x00010000;
pub const ES_AUTOHSCROLL: u32 = 0x0080;
pub const BS_AUTOCHECKBOX: u32 = 0x0003;
pub const LBS_NOTIFY: u32 = 0x0001;
pub const LBS_NOINTEGRALHEIGHT: u32 = 0x0100;
pub const SS_LEFT: u32 = 0;
pub const CW_USEDEFAULT: c_int = @bitCast(@as(c_uint, 0x80000000));

pub const WM_CREATE = 0x0001;
pub const WM_DESTROY = 0x0002;
pub const WM_SIZE = 0x0005;
pub const WM_SETFOCUS = 0x0007;
pub const WM_PAINT = 0x000f;
pub const WM_CLOSE = 0x0010;
pub const WM_ERASEBKGND = 0x0014;
pub const WM_SETFONT = 0x0030;
pub const WM_NCHITTEST = 0x0084;
pub const WM_NCDESTROY = 0x0082;
pub const WM_KEYDOWN = 0x0100;
pub const WM_COMMAND = 0x0111;
pub const WM_INITMENUPOPUP = 0x0117;
pub const WM_MOUSEMOVE = 0x0200;
pub const WM_LBUTTONDOWN = 0x0201;
pub const WM_LBUTTONUP = 0x0202;
pub const WM_CAPTURECHANGED = 0x0215;
pub const WM_SETCURSOR = 0x0020;

pub const HTTRANSPARENT: LRESULT = -1;
pub const VK_RETURN = 0x0d;
pub const VK_ESCAPE = 0x1b;
pub const VK_DELETE = 0x2e;
pub const VK_SHIFT = 0x10;
pub const VK_CONTROL = 0x11;
pub const MK_LBUTTON: WPARAM = 0x1;
pub const MK_SHIFT: WPARAM = 0x4;
pub const MK_CONTROL: WPARAM = 0x8;
pub const VK_LEFT = 0x25;
pub const VK_UP = 0x26;
pub const VK_RIGHT = 0x27;
pub const VK_DOWN = 0x28;

pub const BN_CLICKED = 0;
pub const EN_KILLFOCUS = 0x0200;
pub const LBN_SELCHANGE = 1;
pub const LB_ADDSTRING = 0x0180;
pub const LB_SETCURSEL = 0x0186;
pub const LB_GETCURSEL = 0x0188;
pub const BM_GETCHECK = 0x00f0;
pub const BM_SETCHECK = 0x00f1;

pub const SW_HIDE = 0;
pub const SW_SHOW = 5;
pub const SW_SHOWDEFAULT = 10;
pub const COLOR_BTNFACE = 15;
pub const COLOR_APPWORKSPACE = 12;
pub const GWLP_USERDATA = -21;
pub const MB_OK: u32 = 0;
pub const MB_ICONERROR: u32 = 0x10;
pub const MB_YESNOCANCEL: u32 = 3;
pub const MB_ICONQUESTION: u32 = 0x20;
pub const IDCANCEL = 2;
pub const IDYES = 6;
pub const MF_STRING: u32 = 0;
pub const MF_BYCOMMAND: u32 = 0;
pub const MF_ENABLED: u32 = 0;
pub const MF_GRAYED: u32 = 1;
pub const MF_POPUP: u32 = 0x10;
pub const MF_SEPARATOR: u32 = 0x800;
pub const OFN_OVERWRITEPROMPT: u32 = 0x2;
pub const OFN_PATHMUSTEXIST: u32 = 0x800;
pub const OFN_FILEMUSTEXIST: u32 = 0x1000;
pub const TRANSPARENT = 1;
pub const DT_SINGLELINE: c_uint = 0x20;
pub const DT_VCENTER: c_uint = 0x4;
pub const DT_END_ELLIPSIS: c_uint = 0x8000;
pub const PS_SOLID = 0;
pub const NULL_BRUSH = 5;
pub const DKGRAY_BRUSH = 3;
pub const SWP_NOACTIVATE: c_uint = 0x10;
pub const SWP_SHOWWINDOW: c_uint = 0x40;
pub const DEFAULT_CHARSET = 1;
pub const CLEARTYPE_QUALITY = 5;
pub const IDC_ARROW: Resource = @ptrFromInt(32512);
pub const IDC_SIZENWSE: Resource = @ptrFromInt(32642);
pub const IDC_SIZENESW: Resource = @ptrFromInt(32643);
pub const IDC_SIZEWE: Resource = @ptrFromInt(32644);
pub const IDC_SIZENS: Resource = @ptrFromInt(32645);
pub const IDC_SIZEALL: Resource = @ptrFromInt(32646);
pub const IDC_CROSS: Resource = @ptrFromInt(32515);
pub const IDI_APPLICATION: Resource = @ptrFromInt(32512);

pub extern "user32" fn RegisterClassExW(*const WNDCLASSEXW) callconv(.winapi) u16;
pub extern "user32" fn CreateWindowExW(ex_style: u32, class: [*:0]const u16, text: ?[*:0]const u16, style: u32, x: c_int, y: c_int, w: c_int, h: c_int, parent: ?HWND, menu: ?HMENU, instance: ?HINSTANCE, param: ?*anyopaque) callconv(.winapi) ?HWND;
pub extern "user32" fn DestroyWindow(?HWND) callconv(.winapi) BOOL;
pub extern "user32" fn DefWindowProcW(HWND, c_uint, WPARAM, LPARAM) callconv(.winapi) LRESULT;
pub extern "user32" fn ShowWindow(?HWND, c_int) callconv(.winapi) BOOL;
pub extern "user32" fn UpdateWindow(?HWND) callconv(.winapi) BOOL;
pub extern "user32" fn MoveWindow(?HWND, x: c_int, y: c_int, w: c_int, h: c_int, repaint: BOOL) callconv(.winapi) BOOL;
pub extern "user32" fn SetWindowPos(?HWND, after: ?HWND, x: c_int, y: c_int, w: c_int, h: c_int, flags: c_uint) callconv(.winapi) BOOL;
pub extern "user32" fn GetClientRect(?HWND, *RECT) callconv(.winapi) BOOL;
pub extern "user32" fn InvalidateRect(?HWND, ?*const RECT, erase: BOOL) callconv(.winapi) BOOL;
pub extern "user32" fn GetMessageW(*MSG, ?HWND, c_uint, c_uint) callconv(.winapi) BOOL;
pub extern "user32" fn TranslateMessage(*const MSG) callconv(.winapi) BOOL;
pub extern "user32" fn DispatchMessageW(*const MSG) callconv(.winapi) LRESULT;
pub extern "user32" fn PostQuitMessage(c_int) callconv(.winapi) void;
pub extern "user32" fn SendMessageW(?HWND, c_uint, WPARAM, LPARAM) callconv(.winapi) LRESULT;
pub extern "user32" fn GetWindowLongPtrW(?HWND, c_int) callconv(.winapi) isize;
pub extern "user32" fn SetWindowLongPtrW(?HWND, c_int, isize) callconv(.winapi) isize;
pub extern "user32" fn LoadCursorW(?HINSTANCE, Resource) callconv(.winapi) ?HCURSOR;
pub extern "user32" fn LoadIconW(?HINSTANCE, Resource) callconv(.winapi) ?HICON;
pub extern "user32" fn SetCursor(?HCURSOR) callconv(.winapi) ?HCURSOR;
pub extern "user32" fn GetDpiForWindow(?HWND) callconv(.winapi) c_uint;
pub extern "user32" fn BeginPaint(?HWND, *PAINTSTRUCT) callconv(.winapi) ?HDC;
pub extern "user32" fn EndPaint(?HWND, *const PAINTSTRUCT) callconv(.winapi) BOOL;
pub extern "user32" fn FillRect(?HDC, *const RECT, ?HBRUSH) callconv(.winapi) c_int;
pub extern "user32" fn DrawTextW(?HDC, [*]const u16, len: c_int, *RECT, format: c_uint) callconv(.winapi) c_int;
pub extern "user32" fn GetSysColorBrush(c_int) callconv(.winapi) ?HBRUSH;
pub extern "user32" fn SetCapture(?HWND) callconv(.winapi) ?HWND;
pub extern "user32" fn ReleaseCapture() callconv(.winapi) BOOL;
pub extern "user32" fn SetFocus(?HWND) callconv(.winapi) ?HWND;
pub extern "user32" fn GetFocus() callconv(.winapi) ?HWND;
pub extern "user32" fn GetParent(?HWND) callconv(.winapi) ?HWND;
pub extern "user32" fn GetKeyState(c_int) callconv(.winapi) i16;
pub extern "user32" fn SetWindowTextW(?HWND, [*:0]const u16) callconv(.winapi) BOOL;
pub extern "user32" fn GetWindowTextW(?HWND, [*]u16, c_int) callconv(.winapi) c_int;
pub extern "user32" fn MessageBoxW(?HWND, [*:0]const u16, [*:0]const u16, u32) callconv(.winapi) c_int;
pub extern "user32" fn CreateMenu() callconv(.winapi) ?HMENU;
pub extern "user32" fn CreatePopupMenu() callconv(.winapi) ?HMENU;
pub extern "user32" fn AppendMenuW(?HMENU, flags: u32, id: usize, text: ?[*:0]const u16) callconv(.winapi) BOOL;
pub extern "user32" fn EnableMenuItem(?HMENU, id: c_uint, flags: u32) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetConsoleWindow() callconv(.winapi) ?HWND;
pub extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) ?HINSTANCE;
pub extern "kernel32" fn MulDiv(c_int, c_int, c_int) callconv(.winapi) c_int;
pub extern "kernel32" fn FreeConsole() callconv(.winapi) BOOL;
pub extern "kernel32" fn GetConsoleProcessList(list: [*]u32, count: u32) callconv(.winapi) u32;
pub extern "gdi32" fn CreateFontW(c_int, c_int, c_int, c_int, c_int, u32, u32, u32, u32, u32, u32, u32, u32, [*:0]const u16) callconv(.winapi) ?HFONT;
pub extern "gdi32" fn CreateSolidBrush(u32) callconv(.winapi) ?HBRUSH;
pub extern "gdi32" fn CreatePen(style: c_int, width: c_int, color: u32) callconv(.winapi) ?HPEN;
pub extern "gdi32" fn GetStockObject(c_int) callconv(.winapi) ?HGDIOBJ;
pub extern "gdi32" fn SelectObject(?HDC, ?HGDIOBJ) callconv(.winapi) ?HGDIOBJ;
pub extern "gdi32" fn DeleteObject(?HGDIOBJ) callconv(.winapi) BOOL;
pub extern "gdi32" fn Rectangle(?HDC, c_int, c_int, c_int, c_int) callconv(.winapi) BOOL;
pub extern "gdi32" fn SetBkMode(?HDC, c_int) callconv(.winapi) c_int;
pub extern "gdi32" fn SetTextColor(?HDC, u32) callconv(.winapi) u32;
pub extern "comctl32" fn SetWindowSubclass(?HWND, SUBCLASSPROC, id: usize, data: usize) callconv(.winapi) BOOL;
pub extern "comctl32" fn DefSubclassProc(HWND, c_uint, WPARAM, LPARAM) callconv(.winapi) LRESULT;
pub extern "comdlg32" fn GetOpenFileNameW(*OPENFILENAMEW) callconv(.winapi) BOOL;
pub extern "comdlg32" fn GetSaveFileNameW(*OPENFILENAMEW) callconv(.winapi) BOOL;

/// The x and y of a mouse message's LPARAM
pub fn point(lparam: LPARAM) POINT {
    const bits: usize = @bitCast(lparam);
    return .{ .x = @as(i16, @bitCast(@as(u16, @truncate(bits)))), .y = @as(i16, @bitCast(@as(u16, @truncate(bits >> 16)))) };
}

/// A color as GDI takes it
pub fn rgb(r: u8, g: u8, b: u8) u32 {
    return @as(u32, r) | (@as(u32, g) << 8) | (@as(u32, b) << 16);
}
