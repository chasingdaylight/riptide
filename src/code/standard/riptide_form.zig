//! RIPTIDE's standard form code: makes a form's window and its controls from
//! the form's table, runs the message loop, and calls the handlers the
//! table's rows name. RIPTIDE writes this file into a project once; it is the
//! project's own from then on. It takes Win32 from zigwin32, as the module
//! `win32`.

const std = @import("std");
const win32 = @import("win32").everything;

/// The kinds of control a form's table holds
pub const Kind = enum { label, button, checkbox, radio, groupbox, textbox, listbox, combobox };

/// A function that handles an event of a form's control
pub const Handler = *const fn (form: *Instance) void;

/// A row of a form's table: one control. Positions and sizes are pixels at
/// 96 DPI; `create` scales them by the window's DPI.
pub const Control = struct {
    kind: Kind,
    text: []const u8 = "",
    x: i32 = 0,
    y: i32 = 0,
    width: i32,
    height: i32,
    /// The events' handlers; a row that names none does nothing for the event
    click: ?Handler = null,
    change: ?Handler = null,
    select: ?Handler = null,
};

/// A form's description: its window and its table
pub const Form = struct {
    title: []const u8 = "",
    width: i32 = 480,
    height: i32 = 320,
    controls: []const Control = &.{},
};

/// A form being shown. It must stay where it is once `create` was called:
/// the window keeps a pointer to it.
pub const Instance = struct {
    desc: *const Form,
    /// One per row of the table, indexed by the form's enumeration of its controls
    controls: []?win32.HWND,
    hwnd: ?win32.HWND = null,
    font: ?win32.HFONT = null,
    /// For the project's own use
    user: ?*anyopaque = null,

    pub const CreateError = error{ CreateFailed, TextTooLong, InvalidUtf8, TooFewHandles };

    /// Makes the form's window and its controls and shows it as `show` says
    pub fn create(self: *Instance, instance: ?win32.HINSTANCE, show: win32.SHOW_WINDOW_CMD) CreateError!void {
        if (self.controls.len < self.desc.controls.len) return error.TooFewHandles;
        const wc: win32.WNDCLASSEXW = .{
            .cbSize = @sizeOf(win32.WNDCLASSEXW),
            .style = .{},
            .lpfnWndProc = proc,
            .cbClsExtra = 0,
            .cbWndExtra = 0,
            .hInstance = instance,
            .hIcon = win32.LoadIconW(null, win32.IDI_APPLICATION),
            .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
            .hbrBackground = @ptrFromInt(@as(usize, @backingInt(win32.COLOR_BTNFACE)) + 1),
            .lpszMenuName = null,
            .lpszClassName = class_name,
            .hIconSm = null,
        };
        if (win32.RegisterClassExW(&wc) == 0 and win32.GetLastError() != win32.ERROR_CLASS_ALREADY_EXISTS) return error.CreateFailed;

        var title: [max_text:0]u16 = undefined;
        const dpi = win32.GetDpiForSystem();
        var rect: win32.RECT = .{ .left = 0, .top = 0, .right = scale(self.desc.width, dpi), .bottom = scale(self.desc.height, dpi) };
        _ = win32.AdjustWindowRectExForDpi(&rect, win32.WS_OVERLAPPEDWINDOW, 0, win32.WS_EX_CONTROLPARENT, dpi);
        const made = win32.CreateWindowExW(win32.WS_EX_CONTROLPARENT, class_name, try wide(&title, self.desc.title), win32.WS_OVERLAPPEDWINDOW, win32.CW_USEDEFAULT, win32.CW_USEDEFAULT, rect.right - rect.left, rect.bottom - rect.top, null, null, instance, self);
        if (made == null) return error.CreateFailed;
        _ = win32.ShowWindow(self.hwnd, show);
        _ = win32.UpdateWindow(self.hwnd);
        _ = win32.SetFocus(win32.GetNextDlgTabItem(self.hwnd, null, 0));
    }

    /// Runs the message loop until it is told to quit, and returns the exit code
    pub fn run(self: *Instance) u8 {
        var msg: win32.MSG = undefined;
        while (win32.GetMessageW(&msg, null, 0, 0) > 0) {
            // the Tab key and the other keys of a dialog
            if (self.hwnd != null and win32.IsDialogMessageW(self.hwnd, &msg) != 0) continue;
            _ = win32.TranslateMessage(&msg);
            _ = win32.DispatchMessageW(&msg);
        }
        return @truncate(msg.wParam);
    }

    /// The window of the control `which`, a tag of the form's enumeration
    pub fn control(self: *const Instance, which: anytype) ?win32.HWND {
        return self.controls[@backingInt(which)];
    }
};

const class_name = std.unicode.utf8ToUtf16LeStringLiteral("RiptideForm");
/// The ID of a form's first control; the others follow in the table's order
const first_id = 1001;
/// The longest text of a control or title, in UTF-16 units
const max_text = 1024;
const font_points = 9;

/// What a kind of control is in Win32
const Info = struct {
    class: []const u8,
    style: u32,
    ex_style: u32 = 0,
    /// The notification codes of the events this kind has
    click: ?u32 = null,
    change: ?u32 = null,
    select: ?u32 = null,
};

fn info(kind: Kind) Info {
    const tabstop = bits(win32.WS_TABSTOP);
    const edge = bits(win32.WS_EX_CLIENTEDGE);
    return switch (kind) {
        .label => .{ .class = "STATIC", .style = bits(win32.SS_LEFT) },
        .button => .{ .class = "BUTTON", .style = tabstop | bits(win32.BS_PUSHBUTTON), .click = win32.BN_CLICKED },
        .checkbox => .{ .class = "BUTTON", .style = tabstop | bits(win32.BS_AUTOCHECKBOX), .click = win32.BN_CLICKED },
        .radio => .{ .class = "BUTTON", .style = tabstop | bits(win32.BS_AUTORADIOBUTTON), .click = win32.BN_CLICKED },
        .groupbox => .{ .class = "BUTTON", .style = bits(win32.BS_GROUPBOX) },
        .textbox => .{ .class = "EDIT", .style = tabstop | bits(win32.ES_AUTOHSCROLL), .ex_style = edge, .change = win32.EN_CHANGE },
        .listbox => .{ .class = "LISTBOX", .style = tabstop | bits(win32.WS_VSCROLL) | bits(win32.LBS_NOTIFY) | bits(win32.LBS_NOINTEGRALHEIGHT), .ex_style = edge, .select = win32.LBN_SELCHANGE },
        .combobox => .{ .class = "COMBOBOX", .style = tabstop | bits(win32.WS_VSCROLL) | bits(win32.CBS_DROPDOWNLIST), .select = win32.CBN_SELCHANGE },
    };
}

/// A style or flag as a number, whichever of zigwin32's types it has
fn bits(style: anytype) u32 {
    const T = @TypeOf(style);
    return switch (@typeInfo(T)) {
        .@"struct" => @as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(style)),
        .@"enum" => @backingInt(style),
        else => @bitCast(@as(i32, style)),
    };
}

fn scale(value: i32, dpi: u32) i32 {
    return win32.MulDiv(value, @intCast(dpi), 96);
}

/// `text` as Windows takes it, in `buf`
fn wide(buf: *[max_text:0]u16, text: []const u8) error{ TextTooLong, InvalidUtf8 }![*:0]const u16 {
    const len = std.unicode.calcUtf16LeLen(text) catch return error.InvalidUtf8;
    if (len > max_text) return error.TextTooLong;
    _ = std.unicode.utf8ToUtf16Le(buf, text) catch return error.InvalidUtf8;
    buf[len] = 0;
    return buf;
}

/// Makes the controls of the table; false when one could not be made
fn controls(form: *Instance) bool {
    const dpi = win32.GetDpiForWindow(form.hwnd);
    form.font = win32.CreateFontW(-win32.MulDiv(font_points, @intCast(dpi), 72), 0, 0, 0, @intCast(bits(win32.FW_NORMAL)), 0, 0, 0, bits(win32.DEFAULT_CHARSET), bits(win32.OUT_DEFAULT_PRECIS), bits(win32.CLIP_DEFAULT_PRECIS), bits(win32.CLEARTYPE_QUALITY), bits(win32.DEFAULT_PITCH) | bits(win32.FF_DONTCARE), std.unicode.utf8ToUtf16LeStringLiteral("Segoe UI"));
    const instance: ?win32.HINSTANCE = @ptrFromInt(@as(usize, @bitCast(win32.GetWindowLongPtrW(form.hwnd, win32.GWLP_HINSTANCE))));
    var class: [max_text:0]u16 = undefined;
    var text: [max_text:0]u16 = undefined;
    for (form.desc.controls, form.controls[0..form.desc.controls.len], 0..) |*row, *hwnd, i| {
        const kind = info(row.kind);
        const style = bits(win32.WS_CHILD) | bits(win32.WS_VISIBLE) | kind.style;
        const id: usize = first_id + i;
        hwnd.* = win32.CreateWindowExW(@bitCast(kind.ex_style), wide(&class, kind.class) catch return false, wide(&text, row.text) catch return false, @bitCast(style), scale(row.x, dpi), scale(row.y, dpi), scale(row.width, dpi), scale(row.height, dpi), form.hwnd, @ptrFromInt(id), instance, null);
        if (hwnd.* == null) return false;
        _ = win32.SendMessageW(hwnd.*, win32.WM_SETFONT, @intFromPtr(form.font), 1);
    }
    return true;
}

/// The handler the row at `index` names for the notification `code`, if any
fn handler(form: *const Instance, index: usize, code: u32) ?Handler {
    if (index >= form.desc.controls.len) return null;
    const row = &form.desc.controls[index];
    const kind = info(row.kind);
    if (kind.click == code) return row.click;
    if (kind.change == code) return row.change;
    if (kind.select == code) return row.select;
    return null;
}

fn proc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    const stored: ?*Instance = @ptrFromInt(@as(usize, @bitCast(win32.GetWindowLongPtrW(hwnd, win32.GWLP_USERDATA))));
    const found = if (message == win32.WM_NCCREATE) created: {
        const params: *const win32.CREATESTRUCTW = @ptrFromInt(@as(usize, @bitCast(lparam)));
        const made: *Instance = @ptrCast(@alignCast(params.lpCreateParams orelse break :created stored));
        made.hwnd = hwnd;
        _ = win32.SetWindowLongPtrW(hwnd, win32.GWLP_USERDATA, @bitCast(@intFromPtr(made)));
        break :created made;
    } else stored;
    const form = found orelse return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    switch (message) {
        win32.WM_CREATE => return if (controls(form)) 0 else -1,
        win32.WM_COMMAND => {
            const id: u16 = @truncate(wparam);
            const code: u16 = @truncate(wparam >> 16);
            if (id >= first_id) {
                if (handler(form, id - first_id, code)) |handle| {
                    handle(form);
                    return 0;
                }
            }
        },
        win32.WM_DESTROY => {
            if (form.font) |font| _ = win32.DeleteObject(font);
            form.font = null;
            form.hwnd = null;
            win32.PostQuitMessage(0);
            return 0;
        },
        else => {},
    }
    return win32.DefWindowProcW(hwnd, message, wparam, lparam);
}
