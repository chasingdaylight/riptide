//! RIPTIDE's standard form code: makes a form's window and its controls from
//! the form's table, runs the message loop, and calls the handlers the
//! table's rows name. RIPTIDE writes this file into a project once; it is the
//! project's own from then on. It takes all its Win32 from rstd, as the
//! module `rstd`, and declares none of it.

const std = @import("std");
const rstd = @import("rstd");

const commctrl = rstd.windows.commctrl;
const win32 = rstd.win32.everything;

/// The kinds of control a form's table holds
pub const Kind = enum { label, button, checkbox, radio, groupbox, textbox, listbox, combobox, progressbar, slider, datepicker, listview, treeview, tabs, statusbar, picture };

/// How a label lines up its text
pub const Alignment = enum { left, center, right };

/// The sides of the form a control keeps its distance to as the form is
/// resized, as Windows Forms has them; none named is left and top. An axis
/// with no side named keeps its start, or with `none` its place in
/// proportion; both sides of an axis stretch the control along it.
pub const Anchor = struct {
    left: bool = false,
    top: bool = false,
    right: bool = false,
    bottom: bool = false,
    none: bool = false,
};

/// The edge of the form a control sticks to, across it, or the room it
/// fills; docked controls take their room in the table's order
pub const Dock = enum { none, top, bottom, left, right, fill };

/// A function that handles an event of a form's control
pub const Handler = *const fn (form: *Instance) void;
/// A function that says whether the form may close
pub const CloseHandler = *const fn (form: *Instance) bool;
/// A function given the virtual-key code of a key pressed in a control,
/// before the control acts on it; it says whether it handled the key, which
/// the control then does not see
pub const KeyHandler = *const fn (form: *Instance, key: u16) bool;
/// A function given a character typed in a control, a UTF-16 unit; it says
/// whether it handled it, which the control then does not see
pub const CharacterHandler = *const fn (form: *Instance, character: u16) bool;

/// A row of a form's table: one control. Positions and sizes are pixels at
/// 96 DPI; `create` scales them by the window's DPI.
pub const Control = struct {
    kind: Kind,
    text: []const u8 = "",
    /// A picture's or a button's image, by the path of its .ico or .bmp file
    /// relative to the form's file, which names its resource in the
    /// project's resources.rc (see `resourceName`); empty for none
    image: []const u8 = "",
    x: i32 = 0,
    y: i32 = 0,
    width: i32,
    height: i32,
    /// Settings, each off unless the row turns it on: grayed, not shown
    disabled: bool = false,
    hidden: bool = false,
    /// A text box's: its text cannot be edited, is shown as dots, has several lines
    read_only: bool = false,
    password: bool = false,
    multiline: bool = false,
    /// A button's: Enter presses it
    default_button: bool = false,
    /// A list's or combo box's: its entries are kept sorted
    sorted: bool = false,
    /// A label's
    alignment: Alignment = .left,
    /// How it follows the form's edges when the form is resized
    anchor: Anchor = .{},
    dock: Dock = .none,
    /// A tab control's pages, by their titles
    pages: []const []const u8 = &.{},
    /// The place in the table of the tab control the control is on a page
    /// of, `@backingInt(Control.NAME)`, and that page, counted from 1; 0 for none
    tab: u16 = 0,
    page: u16 = 0,
    /// A progress bar's or slider's range and value; 0 to 0 is 0 to 100
    minimum: i32 = 0,
    maximum: i32 = 100,
    value: i32 = 0,
    /// The events' handlers; a row that names none does nothing for the event
    click: ?Handler = null,
    change: ?Handler = null,
    select: ?Handler = null,
    double_click: ?Handler = null,
    got_focus: ?Handler = null,
    lost_focus: ?Handler = null,
    /// A text box's keys: one pressed, and a character typed
    key_down: ?KeyHandler = null,
    character: ?CharacterHandler = null,
};

/// The keys a menu item's shortcut can be: letters, digits (`d0`), function
/// keys and the others below; `none` for no shortcut
pub const Key = enum { none, a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z, d0, d1, d2, d3, d4, d5, d6, d7, d8, d9, f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12, f13, f14, f15, f16, f17, f18, f19, f20, f21, f22, f23, f24, insert, delete, home, end, page_up, page_down, left, up, right, down, space, enter, escape, backspace, tab, plus, minus, comma, period };

/// A menu item's shortcut: its key, with any of Ctrl, Shift and Alt
pub const Shortcut = struct {
    key: Key = .none,
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,
};

/// An item of a form's menu bar or of a submenu: a command, a submenu
/// (`items`), or a separator
pub const MenuItem = struct {
    text: []const u8 = "",
    /// The letter or digit Alt picks it by, which its text has; 0 for none
    letter: u8 = 0,
    /// The keys that click it from anywhere in the form; shown after its text
    shortcut: Shortcut = .{},
    /// A line between items, with nothing else
    separator: bool = false,
    click: ?Handler = null,
    items: []const MenuItem = &.{},
};

/// A form's description: its window and its table
pub const Form = struct {
    title: []const u8 = "",
    /// The window's icon, by the path of its `.ico` file relative to the
    /// form's file, which names its resource in the project's resources.rc
    /// (see `resourceName`); empty for none
    icon: []const u8 = "",
    width: i32 = 480,
    height: i32 = 320,
    /// The smallest the user may make the client area; 0 for no limit
    min_width: i32 = 0,
    min_height: i32 = 0,
    /// The form's own events' handlers: its controls were made and the window
    /// is about to be shown; its client area changed size while shown; it is
    /// about to close, which the handler may refuse
    load: ?Handler = null,
    resize: ?Handler = null,
    closing: ?CloseHandler = null,
    /// The menu bar; empty for none
    menu: []const MenuItem = &.{},
    controls: []const Control = &.{},
    /// The order the Tab key takes the controls in, by their places in the
    /// table (see `tabOrder`); empty for the table's order
    tab_order: []const u16 = &.{},
};

/// The name RIPTIDE gives, in the project's resources.rc, the resource of
/// the file a form names by `path`: `RIPTIDE_`, then each character of the
/// path, an ASCII letter in capitals, a digit as it is, any other an
/// underscore; in `buf`
pub fn resourceName(buf: *[max_text:0]u16, path: []const u8) error{ TextTooLong, InvalidUtf8 }![:0]const u16 {
    const prefix = "RIPTIDE_";
    for (prefix, 0..) |c, i| buf[i] = c;
    var n: usize = prefix.len;
    const view = std.unicode.Utf8View.init(path) catch return error.InvalidUtf8;
    var it = view.iterator();
    while (it.nextCodepoint()) |c| {
        if (n == max_text) return error.TextTooLong;
        buf[n] = if (c < 0x80 and std.ascii.isAlphanumeric(@intCast(c))) std.ascii.toUpper(@intCast(c)) else '_';
        n += 1;
    }
    buf[n] = 0;
    return buf[0..n :0];
}

/// A form's tab order from the tags of its enumeration of its controls:
/// `tabOrder(Control, &.{ .name, .close })`
pub fn tabOrder(comptime E: type, comptime tags: []const E) []const u16 {
    comptime {
        var places: [tags.len]u16 = undefined;
        for (tags, &places) |tag, *place| place.* = @backingInt(tag);
        const result = places;
        return &result;
    }
}

/// A form being shown. It must stay where it is once `create` was called:
/// the window keeps a pointer to it.
pub const Instance = struct {
    desc: *const Form,
    /// One per row of the table, indexed by the form's enumeration of its controls
    controls: []?win32.HWND,
    hwnd: ?win32.HWND = null,
    font: ?win32.HFONT = null,
    /// The menu's shortcuts
    accel: ?win32.HACCEL = null,
    /// The form that owns this one, set before `create`: this one stays above
    /// it, and goes when it does
    owner: ?*Instance = null,
    /// What `close` gave, which `showModal` returns; 0 when the form was closed another way
    result: i32 = 0,
    /// Whether `showModal` shows it
    modal: bool = false,
    /// Whether the controls are made; what they tell before that is no event
    made: bool = false,
    /// The control that had the focus when the form was deactivated
    focus: ?win32.HWND = null,
    /// For the project's own use
    user: ?*anyopaque = null,

    pub const CreateError = error{ CreateFailed, TextTooLong, InvalidUtf8, TooFewHandles, MenuTooLarge };

    /// Makes the form's window and its controls, owned by `owner` if it has
    /// one, and shows it as `show` says; a window that this makes active gives
    /// the focus to its first control, unless `load` gave it to another
    pub fn create(self: *Instance, instance: ?win32.HINSTANCE, show: win32.SHOW_WINDOW_CMD) CreateError!void {
        if (self.controls.len < self.desc.controls.len) return error.TooFewHandles;
        // the window classes of the common controls
        _ = win32.InitCommonControlsEx(&.{ .dwSize = @sizeOf(win32.INITCOMMONCONTROLSEX), .dwICC = .{ .PROGRESS_CLASS = 1, .BAR_CLASSES = 1, .DATE_CLASSES = 1, .LISTVIEW_CLASSES = 1, .TREEVIEW_CLASSES = 1 } });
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
        const bar = try makeMenu(self.desc.menu);
        const accel = makeAccelerators(self.desc.menu) catch |err| {
            if (bar) |m| _ = win32.DestroyMenu(m);
            return err;
        };
        var rect: win32.RECT = .{ .left = 0, .top = 0, .right = scale(self.desc.width, dpi), .bottom = scale(self.desc.height, dpi) };
        _ = win32.AdjustWindowRectExForDpi(&rect, window_style, @intFromBool(bar != null), window_ex_style, dpi);
        const made = win32.CreateWindowExW(window_ex_style, class_name, try wide(&title, self.desc.title), window_style, win32.CW_USEDEFAULT, win32.CW_USEDEFAULT, rect.right - rect.left, rect.bottom - rect.top, if (self.owner) |o| o.hwnd else null, bar, instance, self);
        if (made == null) {
            if (bar) |m| _ = win32.DestroyMenu(m);
            if (accel) |a| _ = win32.DestroyAcceleratorTable(a);
            return error.CreateFailed;
        }
        self.accel = accel;
        if (self.desc.load) |load| load(self);
        _ = win32.ShowWindow(self.hwnd, show);
        _ = win32.UpdateWindow(self.hwnd);
        // one hidden or shown without activating takes no focus; one that
        // `load` gave to a control stays there
        if (win32.GetActiveWindow() == self.hwnd and win32.IsChild(self.hwnd, win32.GetFocus()) == 0) {
            if (self.nextTabStop(null, false)) |first| giveFocus(self, first);
        }
    }

    /// Runs the message loop of the thread's forms until it is told to quit,
    /// when the last form closes, and returns the exit code
    pub fn run(self: *Instance) u8 {
        _ = self;
        var msg: win32.MSG = undefined;
        while (win32.GetMessageW(&msg, null, 0, 0) > 0) dispatch(&msg);
        return @truncate(msg.wParam);
    }

    /// Shows the form as a modal dialog of `owner`, which takes no input until
    /// the form closes, and returns the result `close` gave
    pub fn showModal(self: *Instance, instance: ?win32.HINSTANCE, owner: *Instance, show: win32.SHOW_WINDOW_CMD) CreateError!i32 {
        self.owner = owner;
        self.result = 0;
        self.modal = true;
        defer self.modal = false;
        try self.create(instance, show);
        _ = win32.EnableWindow(owner.hwnd, 0);
        var msg: win32.MSG = undefined;
        while (self.hwnd != null) {
            const got = win32.GetMessageW(&msg, null, 0, 0);
            if (got <= 0) {
                // the program is ending: so does the loop of `run`
                if (got == 0) win32.PostQuitMessage(@bitCast(@as(u32, @truncate(msg.wParam))));
                break;
            }
            dispatch(&msg);
        }
        _ = win32.EnableWindow(owner.hwnd, 1);
        return self.result;
    }

    /// Closes the form, giving `showModal` the result `result`
    pub fn close(self: *Instance, result: i32) void {
        self.result = result;
        // a modal form's owner takes input again before the form goes, so it is the one activated
        if (self.modal) enableOwner(self);
        if (self.hwnd) |hwnd| _ = win32.DestroyWindow(hwnd);
    }

    /// On Tab or Shift+Tab in the form, moves the focus by its tab order, or
    /// the rows' order. Returns whether it took the message.
    fn tab(self: *Instance, msg: *const win32.MSG) bool {
        if (msg.message != win32.WM_KEYDOWN or msg.wParam != @backingInt(win32.VK_TAB)) return false;
        const form = self.hwnd orelse return false;
        if (msg.hwnd != form and win32.IsChild(form, msg.hwnd) == 0) return false;
        if (win32.GetKeyState(@backingInt(win32.VK_CONTROL)) < 0) return false;
        const next = self.nextTabStop(win32.GetFocus(), win32.GetKeyState(@backingInt(win32.VK_SHIFT)) < 0) orelse return true;
        showFocus(self);
        focusTabStop(self, next);
        return true;
    }

    /// On a label's `&` letter, typed with Alt or where the control with the
    /// focus takes no characters, moves the focus as `mnemonic` says. Returns
    /// whether it took the message.
    fn labelKey(self: *Instance, msg: *const win32.MSG) bool {
        if (msg.message != win32.WM_SYSCHAR and msg.message != win32.WM_CHAR) return false;
        const form = self.hwnd orelse return false;
        if (msg.hwnd != form and win32.IsChild(form, msg.hwnd) == 0) return false;
        if (msg.message == win32.WM_CHAR) {
            const asked: isize = @bitCast(@intFromPtr(msg));
            const code: usize = @bitCast(win32.SendMessageW(msg.hwnd, win32.WM_GETDLGCODE, msg.wParam, asked));
            if (code & (win32.DLGC_WANTCHARS | win32.DLGC_WANTMESSAGE) != 0) return false;
        }
        const next = self.mnemonic(@truncate(msg.wParam)) orelse return false;
        showFocus(self);
        focusTabStop(self, next);
        return true;
    }

    /// The control a label's `&` letter `letter` takes the focus to: the
    /// next tab stop after the first visible, enabled label with that
    /// letter, by the form's tab order or the rows' order, as a dialog's
    /// label gives it to the next control in the dialog's own order; null
    /// for none
    pub fn mnemonic(self: *const Instance, letter: u16) ?win32.HWND {
        for (self.desc.controls, 0..) |*row, i| {
            if (row.kind != .label or !hasLetter(row.text, letter)) continue;
            const window = self.controlAt(i) orelse continue;
            if (usable(window, 0)) return self.nextTabStop(window, false);
        }
        return null;
    }

    /// On an arrow key in a control that does not take the arrows, moves the
    /// focus within its group by the rows' order, and clicks a radio button
    /// it comes to, as a dialog does. Returns whether it took the message.
    fn arrow(self: *Instance, msg: *const win32.MSG) bool {
        if (msg.message != win32.WM_KEYDOWN) return false;
        const back = switch (msg.wParam) {
            @backingInt(win32.VK_LEFT), @backingInt(win32.VK_UP) => true,
            @backingInt(win32.VK_RIGHT), @backingInt(win32.VK_DOWN) => false,
            else => return false,
        };
        const form = self.hwnd orelse return false;
        if (msg.hwnd != form and win32.IsChild(form, msg.hwnd) == 0) return false;
        const asked: isize = @bitCast(@intFromPtr(msg));
        const code: usize = @bitCast(win32.SendMessageW(msg.hwnd, win32.WM_GETDLGCODE, msg.wParam, asked));
        if (code & (win32.DLGC_WANTARROWS | win32.DLGC_WANTMESSAGE) != 0) return false;
        const next = self.nextGroupItem(win32.GetFocus(), back) orelse return true;
        showFocus(self);
        giveFocus(self, next);
        const next_code: usize = @bitCast(win32.SendMessageW(next, win32.WM_GETDLGCODE, msg.wParam, asked));
        if (next_code & win32.DLGC_RADIOBUTTON != 0) {
            if (win32.SendMessageW(next, win32.BM_GETCHECK, 0, 0) != @backingInt(win32.BST_CHECKED)) _ = win32.SendMessageW(next, win32.BM_CLICK, 1, 0);
        } else if (next_code & win32.DLGC_HASSETSEL != 0) _ = win32.SendMessageW(next, win32.EM_SETSEL, 0, -1);
        return true;
    }

    /// The control Tab, or Shift+Tab when `back`, takes the focus to from the
    /// control `from`, or from none to the first: by the form's tab order, or
    /// the rows' order without one, the next that is a tab stop, visible and
    /// enabled; of a group's radio buttons, the checked one, or else the first
    pub fn nextTabStop(self: *const Instance, from: ?win32.HWND, back: bool) ?win32.HWND {
        const order = self.desc.tab_order;
        const n = if (order.len == 0) self.desc.controls.len else order.len;
        if (n == 0) return null;
        var at: usize = if (back) 0 else n - 1;
        for (0..n) |k| {
            const window = self.controlAt(if (order.len == 0) k else order[k]) orelse continue;
            if (from) |f| {
                if (window == f or win32.IsChild(window, f) != 0) at = k;
            }
        }
        for (0..n) |_| {
            at = if (back) (at + n - 1) % n else (at + 1) % n;
            if (isTabStop(self, at)) return self.controlAt(if (order.len == 0) at else order[at]);
        }
        return null;
    }

    /// The control an arrow key takes the focus to from the control `from`:
    /// the next, or the one before when `back`, that takes the focus, is
    /// visible and enabled, by the rows' order, among the controls of its
    /// group (see `sameGroup`), going round its ends; from none, in the first
    /// row's group. A tab control is passed by: it takes the arrows for its
    /// tabs, which would keep the focus there
    pub fn nextGroupItem(self: *const Instance, from: ?win32.HWND, back: bool) ?win32.HWND {
        const n = self.desc.controls.len;
        if (n == 0) return null;
        var at: ?usize = null;
        for (0..n) |k| {
            const window = self.controlAt(k) orelse continue;
            if (from) |f| {
                if (window == f or win32.IsChild(window, f) != 0) at = k;
            }
        }
        var k = at orelse if (back) 0 else n - 1;
        for (0..n) |_| {
            k = if (back) (k + n - 1) % n else (k + 1) % n;
            // the kinds made as no tab stop take no focus
            const kind = self.desc.controls[k].kind;
            if (kind == .tabs or info(kind).style & bits(win32.WS_TABSTOP) == 0) continue;
            const window = self.controlAt(k) orelse continue;
            if (usable(window, 0) and sameGroup(self.desc, at orelse 0, k)) return window;
        }
        return null;
    }

    /// Hands a key pressed or a character typed in a control to the handler
    /// its row names; returns whether the handler took it
    fn keyed(self: *Instance, msg: *const win32.MSG) bool {
        if (msg.message != win32.WM_KEYDOWN and msg.message != win32.WM_CHAR) return false;
        for (self.desc.controls, self.controls[0..self.desc.controls.len]) |*row, window| {
            const box = window orelse continue;
            if (msg.hwnd != box and win32.IsChild(box, msg.hwnd) == 0) continue;
            const code: u16 = @truncate(msg.wParam);
            if (msg.message == win32.WM_KEYDOWN) return if (row.key_down) |handle| handle(self, code) else false;
            return if (row.character) |handle| handle(self, code) else false;
        }
        return false;
    }

    /// Whether the form may close: what its closing handler says, if it has one
    fn mayClose(self: *Instance) bool {
        const closing = self.desc.closing orelse return true;
        return closing(self);
    }

    // the window of the control at `place` in the table, if it has one
    fn controlAt(self: *const Instance, place: usize) ?win32.HWND {
        if (place >= self.desc.controls.len) return null;
        return self.controls[place];
    }

    /// The window of the control `which`, a tag of the form's enumeration
    pub fn control(self: *const Instance, which: anytype) ?win32.HWND {
        return self.controls[@backingInt(which)];
    }
};

const class_name = std.unicode.utf8ToUtf16LeStringLiteral("RiptideForm");
/// How many of the thread's forms are open: the last one to close ends the message loop
threadlocal var open_forms: usize = 0;
const window_style = win32.WS_OVERLAPPEDWINDOW;
const window_ex_style = win32.WS_EX_CONTROLPARENT;
/// The ID of a form's first control; the others follow in the table's order
const first_id = 1001;
/// The ID of a form's first menu item; the others follow, depth first
const first_menu_id = 0x4000;
/// The most shortcuts a form's menu has
const max_shortcuts = 1024;
/// The longest text of a control or title, in UTF-16 units
pub const max_text = 1024;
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
    double_click: ?u32 = null,
    got_focus: ?u32 = null,
    lost_focus: ?u32 = null,
    /// The style it needs to send the last three events, if it needs one
    notify: u32 = 0,
};

fn info(kind: Kind) Info {
    const tabstop = bits(win32.WS_TABSTOP);
    const edge = bits(win32.WS_EX_CLIENTEDGE);
    const notify = bits(win32.BS_NOTIFY);
    return switch (kind) {
        .label => .{ .class = "STATIC", .style = bits(win32.SS_LEFT), .double_click = win32.STN_DBLCLK, .notify = bits(win32.SS_NOTIFY) },
        .button => .{ .class = "BUTTON", .style = tabstop | bits(win32.BS_PUSHBUTTON), .click = win32.BN_CLICKED, .got_focus = win32.BN_SETFOCUS, .lost_focus = win32.BN_KILLFOCUS, .notify = notify },
        .checkbox => .{ .class = "BUTTON", .style = tabstop | bits(win32.BS_AUTOCHECKBOX), .click = win32.BN_CLICKED, .got_focus = win32.BN_SETFOCUS, .lost_focus = win32.BN_KILLFOCUS, .notify = notify },
        // checked by the form, by its own groups (see `checkRadio`)
        .radio => .{ .class = "BUTTON", .style = tabstop | bits(win32.BS_RADIOBUTTON), .click = win32.BN_CLICKED, .got_focus = win32.BN_SETFOCUS, .lost_focus = win32.BN_KILLFOCUS, .notify = notify },
        .groupbox => .{ .class = "BUTTON", .style = bits(win32.BS_GROUPBOX) },
        .textbox => .{ .class = "EDIT", .style = tabstop | bits(win32.ES_AUTOHSCROLL), .ex_style = edge, .change = win32.EN_CHANGE, .got_focus = win32.EN_SETFOCUS, .lost_focus = win32.EN_KILLFOCUS },
        .listbox => .{ .class = "LISTBOX", .style = tabstop | bits(win32.WS_VSCROLL) | bits(win32.LBS_NOTIFY) | bits(win32.LBS_NOINTEGRALHEIGHT), .ex_style = edge, .select = win32.LBN_SELCHANGE, .double_click = win32.LBN_DBLCLK, .got_focus = win32.LBN_SETFOCUS, .lost_focus = win32.LBN_KILLFOCUS },
        .combobox => .{ .class = "COMBOBOX", .style = tabstop | bits(win32.WS_VSCROLL) | bits(win32.CBS_DROPDOWNLIST), .select = win32.CBN_SELCHANGE, .got_focus = win32.CBN_SETFOCUS, .lost_focus = win32.CBN_KILLFOCUS },
        .progressbar => .{ .class = win32.PROGRESS_CLASS, .style = 0 },
        // its changes come as WM_HSCROLL
        .slider => .{ .class = win32.TRACKBAR_CLASS, .style = tabstop },
        // their events come as WM_NOTIFY (see `notified`)
        .datepicker => .{ .class = win32.DATETIMEPICK_CLASS, .style = tabstop },
        .listview => .{ .class = win32.WC_LISTVIEW, .style = tabstop | win32.LVS_REPORT | win32.LVS_SINGLESEL | win32.LVS_SHOWSELALWAYS, .ex_style = edge },
        .treeview => .{ .class = win32.WC_TREEVIEW, .style = tabstop | win32.TVS_HASBUTTONS | win32.TVS_HASLINES | win32.TVS_LINESATROOT | win32.TVS_SHOWSELALWAYS, .ex_style = edge },
        // drawn under the controls on its pages (see `controls`)
        .tabs => .{ .class = win32.WC_TABCONTROLW, .style = tabstop },
        // it places itself along the bottom (see `layOut`)
        .statusbar => .{ .class = win32.STATUSCLASSNAME, .style = 0 },
        // its image fills it (see `setImages`)
        .picture => .{ .class = "STATIC", .style = bits(win32.SS_REALSIZECONTROL) },
    };
}

/// The window styles of the control in `row`
fn styleOf(row: *const Control) u32 {
    // overlapping controls are drawn in the order they are stacked
    var style = bits(win32.WS_CHILD) | bits(win32.WS_CLIPSIBLINGS) | info(row.kind).style;
    // a tab control shows its first page
    if (!row.hidden and row.page <= 1) style |= bits(win32.WS_VISIBLE);
    if (row.disabled) style |= bits(win32.WS_DISABLED);
    if (row.double_click != null or row.got_focus != null or row.lost_focus != null) style |= info(row.kind).notify;
    switch (row.kind) {
        .label => style |= switch (row.alignment) {
            .left => bits(win32.SS_LEFT),
            .center => bits(win32.SS_CENTER),
            .right => bits(win32.SS_RIGHT),
        },
        .textbox => {
            if (row.read_only) style |= bits(win32.ES_READONLY);
            if (row.password) style |= bits(win32.ES_PASSWORD);
            // scrolls down instead of across
            if (row.multiline) style = (style & ~bits(win32.ES_AUTOHSCROLL)) | bits(win32.ES_MULTILINE) | bits(win32.ES_AUTOVSCROLL) | bits(win32.ES_WANTRETURN) | bits(win32.WS_VSCROLL);
        },
        .button => {
            if (row.default_button) style |= bits(win32.BS_DEFPUSHBUTTON);
            // an image alone needs a style to be shown
            if (row.text.len == 0 and row.image.len != 0) style |= if (isIcon(row.image)) bits(win32.BS_ICON) else bits(win32.BS_BITMAP);
        },
        .listbox => if (row.sorted) {
            style |= bits(win32.LBS_SORT);
        },
        .combobox => if (row.sorted) {
            style |= bits(win32.CBS_SORT);
        },
        .picture => style |= if (isIcon(row.image)) bits(win32.SS_ICON) else bits(win32.SS_BITMAP),
        else => {},
    }
    return style;
}

/// Whether `window` is visible and enabled and has the styles `also`, by its
/// own styles: IsWindowVisible would also ask that the form be shown
fn usable(window: win32.HWND, also: u32) bool {
    const style: u32 = @bitCast(win32.GetWindowLongW(window, win32.GWL_STYLE));
    return style & also == also and style & bits(win32.WS_VISIBLE) != 0 and style & bits(win32.WS_DISABLED) == 0;
}

/// Whether Tab stops at the control `at` in the tab order, or the rows'
/// order without one. Of a group's radio buttons it stops at the checked one,
/// or else the first; Windows keeps `WS_TABSTOP` only on those checked, and
/// at first every one has it.
fn isTabStop(form: *const Instance, at: usize) bool {
    const order = form.desc.tab_order;
    const place = if (order.len == 0) at else order[at];
    const window = form.controlAt(place) orelse return false;
    if (form.desc.controls[place].kind != .radio) return usable(window, bits(win32.WS_TABSTOP));
    if (!usable(window, 0)) return false;
    if (isChecked(window)) return true;
    for (0..if (order.len == 0) form.desc.controls.len else order.len) |k| {
        const other = if (order.len == 0) k else order[k];
        const beside = form.controlAt(other) orelse continue;
        if (k == at or form.desc.controls[other].kind != .radio) continue;
        if (!usable(beside, 0) or !sameGroup(form.desc, place, other)) continue;
        if (k < at or isChecked(beside)) return false;
    }
    return true;
}

fn isChecked(radio: win32.HWND) bool {
    return win32.SendMessageW(radio, win32.BM_GETCHECK, 0, 0) == @backingInt(win32.BST_CHECKED);
}

/// Gives the focus to the tab stop `window`, and selects its text when it
/// is an edit control, as a dialog does
fn focusTabStop(form: *const Instance, window: win32.HWND) void {
    giveFocus(form, window);
    const code: usize = @bitCast(win32.SendMessageW(window, win32.WM_GETDLGCODE, 0, 0));
    if (code & win32.DLGC_HASSETSEL != 0) _ = win32.SendMessageW(window, win32.EM_SETSEL, 0, -1);
}

/// Whether the first `&` letter of `text`, not one of `&&`, is `letter`,
/// an ASCII letter in either case
fn hasLetter(text: []const u8, letter: u16) bool {
    var i: usize = 0;
    while (i + 1 < text.len) : (i += 1) {
        if (text[i] != '&') continue;
        if (text[i + 1] == '&') {
            i += 1;
            continue;
        }
        const len = std.unicode.utf8ByteSequenceLength(text[i + 1]) catch return false;
        if (i + 1 + len > text.len) return false;
        const c = std.unicode.utf8Decode(text[i + 1 ..][0..len]) catch return false;
        if (c < 0x80 and letter < 0x80) return std.ascii.toLower(@intCast(c)) == std.ascii.toLower(@intCast(letter));
        return c == letter;
    }
    return false;
}

/// The place in the table of the button Enter presses, if a row says one
fn defaultButton(form: *const Instance) ?usize {
    for (form.desc.controls, 0..) |*row, i| {
        if (row.kind == .button and row.default_button) return i;
    }
    return null;
}

/// The place in the table of the button Enter presses: the one with the
/// focus, as in a dialog, or the default one, if a row says one
fn enterButton(form: *const Instance) ?usize {
    if (win32.GetFocus()) |focus| {
        for (form.desc.controls, form.controls[0..form.desc.controls.len], 0..) |*row, window, i| {
            if (row.kind == .button and window == focus) return i;
        }
    }
    return defaultButton(form);
}

/// Gives the focus to the form's control `window`, and the look of the
/// default button to the one Enter then presses. A radio button that takes
/// the focus would click itself.
fn giveFocus(form: *const Instance, window: win32.HWND) void {
    const code: usize = @bitCast(win32.SendMessageW(window, win32.WM_GETDLGCODE, 0, 0));
    const radio = code & win32.DLGC_RADIOBUTTON != 0;
    if (radio) _ = win32.SendMessageW(window, win32.BM_SETDONTCLICK, 1, 0);
    _ = win32.SetFocus(window);
    if (radio) _ = win32.SendMessageW(window, win32.BM_SETDONTCLICK, 0, 0);
    // a handler of the focus may have closed the form
    if (form.hwnd == null) return;
    const button = enterButton(form);
    const mask = bits(win32.BS_TYPEMASK);
    for (form.desc.controls, form.controls[0..form.desc.controls.len], 0..) |*row, hwnd, i| {
        if (row.kind != .button) continue;
        const style: u32 = @bitCast(win32.GetWindowLongW(hwnd, win32.GWL_STYLE));
        const kind = if (button == i) bits(win32.BS_DEFPUSHBUTTON) else bits(win32.BS_PUSHBUTTON);
        if (style & mask != kind) _ = win32.SendMessageW(hwnd, win32.BM_SETSTYLE, @as(u16, @truncate((style & ~mask) | kind)), 1);
    }
}

/// Shows which control has the focus, once a key moves it, as a dialog does
fn showFocus(form: *const Instance) void {
    _ = win32.SendMessageW(form.hwnd, win32.WM_CHANGEUISTATE, (win32.UISF_HIDEFOCUS << 16) | win32.UIS_CLEAR, 0);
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

/// The color the tab control `tabs` paints its pages in, or the form's own
/// when it cannot be had; `dc` is a device context like the control's
fn pageColor(dc: ?win32.HDC, tabs: ?win32.HWND) win32.COLORREF {
    const face: win32.COLORREF = .fromInt(win32.GetSysColor(win32.COLOR_BTNFACE));
    var r: win32.RECT = undefined;
    _ = win32.GetClientRect(tabs, &r);
    _ = win32.SendMessageW(tabs, win32.TCM_ADJUSTRECT, 0, @bitCast(@intFromPtr(&r)));
    const memory = win32.CreateCompatibleDC(dc);
    defer _ = win32.DeleteDC(memory);
    const bitmap = win32.CreateCompatibleBitmap(dc, 1, 1) orelse return face;
    defer _ = win32.DeleteObject(bitmap);
    const before = win32.SelectObject(memory, bitmap);
    defer _ = win32.SelectObject(memory, before);
    // without visual styles it paints no background of its own
    _ = win32.SetPixel(memory, 0, 0, face);
    // the middle of its pages
    _ = win32.SetViewportOrgEx(memory, -@divTrunc(r.left + r.right, 2), -@divTrunc(r.top + r.bottom, 2), null);
    _ = win32.SendMessageW(tabs, win32.WM_PRINTCLIENT, @intFromPtr(memory), win32.PRF_CLIENT);
    _ = win32.SetViewportOrgEx(memory, 0, 0, null);
    const color = win32.GetPixel(memory, 0, 0);
    return if (color == win32.COLORREF.invalid) face else color;
}

/// The brush for what is behind the control `window`, which draws in `dc`,
/// when it is on a page and shows it, a tab control beside its tabs; null otherwise
fn pageBrush(form: *const Instance, dc: ?win32.HDC, window: ?win32.HWND) ?win32.HGDIOBJ {
    if (!form.made) return null;
    const i = std.math.sub(usize, @intCast(@max(win32.GetDlgCtrlID(window), 0)), first_id) catch return null;
    if (i >= form.desc.controls.len or form.controls[i] != window) return null;
    const row = &form.desc.controls[i];
    if (row.page == 0 or row.tab >= form.desc.controls.len) return null;
    switch (row.kind) {
        .label, .button, .checkbox, .radio, .groupbox, .slider, .picture, .tabs => {},
        // the others have a background of their own
        else => return null,
    }
    const color = pageColor(dc, form.controls[row.tab]);
    _ = win32.SetBkColor(dc, color);
    _ = win32.SetDCBrushColor(dc, color);
    return win32.GetStockObject(win32.DC_BRUSH);
}

/// The window procedure of a group box on a page: it draws its frame alone,
/// and what is behind it is not the form
fn groupBox(window: ?win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, id: usize, data: usize) callconv(.winapi) win32.LRESULT {
    _ = .{ id, data };
    if (message != win32.WM_ERASEBKGND) return win32.DefSubclassProc(window, message, wparam, lparam);
    var r: win32.RECT = undefined;
    _ = win32.GetClientRect(window, &r);
    const behind = win32.SendMessageW(win32.GetParent(window), win32.WM_CTLCOLORSTATIC, wparam, @bitCast(@intFromPtr(window)));
    _ = win32.FillRect(@ptrFromInt(wparam), &r, @ptrFromInt(@as(usize, @bitCast(behind))));
    return 1;
}

/// Makes the controls of the table; false when one could not be made
fn controls(form: *Instance) bool {
    const dpi = win32.GetDpiForWindow(form.hwnd);
    form.font = makeFont(dpi);
    const instance: ?win32.HINSTANCE = @ptrFromInt(@as(usize, @bitCast(win32.GetWindowLongPtrW(form.hwnd, win32.GWLP_HINSTANCE))));
    var class: [max_text:0]u16 = undefined;
    var text: [max_text:0]u16 = undefined;
    for (form.desc.controls, form.controls[0..form.desc.controls.len], 0..) |*row, *hwnd, i| {
        const kind = info(row.kind);
        const style = styleOf(row);
        const id: usize = first_id + i;
        hwnd.* = win32.CreateWindowExW(@bitCast(kind.ex_style), wide(&class, kind.class) catch return false, wide(&text, row.text) catch return false, @bitCast(style), scale(row.x, dpi), scale(row.y, dpi), scale(row.width, dpi), scale(row.height, dpi), form.hwnd, @ptrFromInt(id), instance, null);
        if (hwnd.* == null) return false;
        _ = win32.SendMessageW(hwnd.*, win32.WM_SETFONT, @intFromPtr(form.font), 1);
        if (row.kind == .groupbox and row.page != 0) _ = win32.SetWindowSubclass(hwnd.*, groupBox, 1, 0);
        for (row.pages, 0..) |title, p| {
            var item = std.mem.zeroes(win32.TCITEMW);
            item.mask = win32.TCIF_TEXT;
            item.pszText = @constCast(wide(&text, title) catch return false);
            if (win32.SendMessageW(hwnd.*, win32.TCM_INSERTITEMW, p, @bitCast(@intFromPtr(&item))) < 0) return false;
        }
        const maximum = if (row.minimum == 0 and row.maximum == 0) 100 else row.maximum;
        if (row.kind == .progressbar) {
            _ = win32.SendMessageW(hwnd.*, win32.PBM_SETRANGE32, @bitCast(@as(isize, row.minimum)), maximum);
            _ = win32.SendMessageW(hwnd.*, win32.PBM_SETPOS, @bitCast(@as(isize, row.value)), 0);
        } else if (row.kind == .slider) {
            _ = win32.SendMessageW(hwnd.*, win32.TBM_SETRANGEMIN, 0, row.minimum);
            _ = win32.SendMessageW(hwnd.*, win32.TBM_SETRANGEMAX, 0, maximum);
            _ = win32.SendMessageW(hwnd.*, win32.TBM_SETPOS, 1, row.value);
        }
    }
    stack(form);
    for (form.desc.controls, 0..) |*row, tab| {
        if (row.kind != .tabs) continue;
        // a tab control goes under every control on its pages, at any depth
        var lowest: ?win32.HWND = null;
        var next = win32.GetWindow(form.controls[tab], win32.GW_HWNDNEXT);
        while (next) |w| : (next = win32.GetWindow(w, win32.GW_HWNDNEXT)) {
            const i = std.math.sub(usize, @intCast(@max(win32.GetDlgCtrlID(w), 0)), first_id) catch continue;
            if (i < form.desc.controls.len and within(form.desc, i, tab)) lowest = w;
        }
        if (lowest) |w| _ = win32.SetWindowPos(form.controls[tab], w, 0, 0, 0, 0, .{ .NOMOVE = 1, .NOSIZE = 1, .NOACTIVATE = 1 });
        // and shows its first page, within the first pages of those it is on
        showPage(form, tab);
    }
    return true;
}

/// Whether the control at `i` is on a page of the tab control at `tab`, or
/// on a page of a tab control that is, and so on
fn within(desc: *const Form, i: usize, tab: usize) bool {
    var at = i;
    // a loop of pages ends the walk
    for (desc.controls) |_| {
        const row = &desc.controls[at];
        if (row.page == 0 or row.tab >= desc.controls.len) return false;
        at = row.tab;
        if (at == tab) return true;
    }
    return false;
}

/// How many tab controls' pages the control at `i` is on, one within another
fn depthOf(desc: *const Form, i: usize) usize {
    var at = i;
    // a loop of pages ends the walk
    for (0..desc.controls.len) |depth| {
        const row = &desc.controls[at];
        if (row.page == 0 or row.tab >= desc.controls.len) return depth;
        at = row.tab;
    }
    return desc.controls.len;
}

/// The place in the table of the innermost group box the control at `i` lies
/// in: the smallest on the same page, or on none as it, that its top left
/// corner is in, the last of those of one size; null for none
fn boxOf(desc: *const Form, i: usize) ?usize {
    const row = &desc.controls[i];
    var found: ?usize = null;
    var smallest: i64 = std.math.maxInt(i64);
    for (desc.controls, 0..) |*box, k| {
        if (box.kind != .groupbox or k == i or !samePage(box, row)) continue;
        if (row.x < box.x or row.y < box.y or row.x >= box.x + box.width or row.y >= box.y + box.height) continue;
        const area = @as(i64, box.width) * box.height;
        if (area > smallest) continue;
        smallest = area;
        found = k;
    }
    return found;
}

fn samePage(a: *const Control, b: *const Control) bool {
    return a.page == b.page and (a.page == 0 or a.tab == b.tab);
}

/// Whether the controls at `a` and `b` are in one group, as in one container
/// of Windows Forms: in the same group box, or in none and on the same page
/// of a tab control, or on none. The rows' places decide, as designed.
fn sameGroup(desc: *const Form, a: usize, b: usize) bool {
    return samePage(&desc.controls[a], &desc.controls[b]) and boxOf(desc, a) == boxOf(desc, b);
}

/// Checks the radio button at `place`, which was clicked, and unchecks the
/// others of its group, disabled and hidden ones too
fn checkRadio(form: *const Instance, place: usize) void {
    for (form.desc.controls, form.controls[0..form.desc.controls.len], 0..) |*row, window, i| {
        if (row.kind != .radio or !sameGroup(form.desc, place, i)) continue;
        _ = win32.SendMessageW(window, win32.BM_SETCHECK, @backingInt(if (i == place) win32.BST_CHECKED else win32.BST_UNCHECKED), 0);
    }
}

/// Stacks the controls: the group boxes under all the others, whatever their
/// rows, those on pages over those on none; the last row on top of each
fn stack(form: *const Instance) void {
    // null is HWND_TOP
    const flags: win32.SET_WINDOW_POS_FLAGS = .{ .NOMOVE = 1, .NOSIZE = 1, .NOACTIVATE = 1 };
    var depth: usize = 0;
    var deepest: usize = 0;
    while (depth <= deepest) : (depth += 1) {
        for (form.desc.controls, 0..) |*row, i| {
            if (row.kind != .groupbox) continue;
            const d = depthOf(form.desc, i);
            deepest = @max(deepest, d);
            if (d == depth) _ = win32.SetWindowPos(form.controls[i], null, 0, 0, 0, 0, flags);
        }
    }
    for (form.desc.controls, 0..) |*row, i| {
        if (row.kind != .groupbox) _ = win32.SetWindowPos(form.controls[i], null, 0, 0, 0, 0, flags);
    }
}

/// Shows the controls on the selected pages of the tab control at `place` in
/// the table and of the tab controls on those, and hides the others on its
/// pages; the tab control takes the focus of one it hides
fn showPage(form: *const Instance, place: usize) void {
    const focus = win32.GetFocus();
    for (form.desc.controls, form.controls[0..form.desc.controls.len], 0..) |*row, window, i| {
        if (!within(form.desc, i, place)) continue;
        // shown when each page it is on, and each those are on, is selected
        var shown = !row.hidden;
        var at = i;
        for (form.desc.controls) |_| {
            const r = &form.desc.controls[at];
            if (r.page == 0 or r.tab >= form.desc.controls.len or !shown) break;
            shown = win32.SendMessageW(form.controls[r.tab], win32.TCM_GETCURSEL, 0, 0) + 1 == r.page;
            at = r.tab;
        }
        if (!shown and focus != null and (focus == window or win32.IsChild(window, focus) != 0)) {
            if (form.controls[place]) |tabs| giveFocus(form, tabs);
        }
        _ = win32.ShowWindow(window, if (shown) win32.SW_SHOWNA else win32.SW_HIDE);
    }
}

/// The controls' font at `dpi`
fn makeFont(dpi: u32) ?win32.HFONT {
    return win32.CreateFontW(-win32.MulDiv(font_points, @intCast(dpi), 72), 0, 0, 0, @intCast(bits(win32.FW_NORMAL)), 0, 0, 0, bits(win32.DEFAULT_CHARSET), bits(win32.OUT_DEFAULT_PRECIS), bits(win32.CLIP_DEFAULT_PRECIS), bits(win32.CLEARTYPE_QUALITY), bits(win32.DEFAULT_PITCH) | bits(win32.FF_DONTCARE), std.unicode.utf8ToUtf16LeStringLiteral("Segoe UI"));
}

/// Gives the window the form's icon at the sizes of `dpi`, from the
/// program's resources, and lets go of the ones it had; none when the form
/// has none or its resource is missing, nor with `dpi` 0, as the window goes
fn setIcons(form: *const Instance, dpi: u32) void {
    if (form.desc.icon.len == 0) return;
    const hwnd = form.hwnd orelse return;
    var buf: [max_text:0]u16 = undefined;
    const name: ?[*:0]const u16 = if (dpi == 0) null else if (resourceName(&buf, form.desc.icon)) |n| n.ptr else |_| null;
    const instance: ?win32.HINSTANCE = @ptrFromInt(@as(usize, @bitCast(win32.GetWindowLongPtrW(hwnd, win32.GWLP_HINSTANCE))));
    const sizes = [_]struct { which: u32, x: win32.SYSTEM_METRICS_INDEX, y: win32.SYSTEM_METRICS_INDEX }{
        .{ .which = win32.ICON_BIG, .x = win32.SM_CXICON, .y = win32.SM_CYICON },
        .{ .which = win32.ICON_SMALL, .x = win32.SM_CXSMICON, .y = win32.SM_CYSMICON },
    };
    for (sizes) |s| {
        const icon = if (name) |n| win32.LoadImageW(instance, n, win32.IMAGE_ICON, win32.GetSystemMetricsForDpi(s.x, dpi), win32.GetSystemMetricsForDpi(s.y, dpi), .{}) else null;
        const old = win32.SendMessageW(hwnd, win32.WM_SETICON, s.which, @bitCast(@intFromPtr(icon)));
        if (old != 0) _ = win32.DestroyIcon(@ptrFromInt(@as(usize, @bitCast(old))));
    }
}

fn isIcon(path: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(path, ".ico");
}

/// Gives each picture and button the image its row names, from the
/// program's resources, and lets go of the one it had; none when its row
/// names none or its resource is missing, nor with `dpi` 0, as the window
/// goes. A picture's fills it; a button's icon is a small icon, its bitmap
/// its own size scaled to `dpi`, beside its text.
fn setImages(form: *const Instance, dpi: u32) void {
    const hwnd = form.hwnd orelse return;
    const instance: ?win32.HINSTANCE = @ptrFromInt(@as(usize, @bitCast(win32.GetWindowLongPtrW(hwnd, win32.GWLP_HINSTANCE))));
    for (form.desc.controls, form.controls[0..form.desc.controls.len]) |*row, window| {
        if (row.image.len == 0 or (row.kind != .picture and row.kind != .button)) continue;
        const w = window orelse continue;
        const icon = isIcon(row.image);
        const kind = if (icon) win32.IMAGE_ICON else win32.IMAGE_BITMAP;
        var buf: [max_text:0]u16 = undefined;
        const image = if (dpi == 0) null else if (resourceName(&buf, row.image)) |name| loadImage(instance, name, row.kind, w, icon, dpi) else |_| null;
        const set: u32, const get: u32 = if (row.kind == .picture) .{ win32.STM_SETIMAGE, win32.STM_GETIMAGE } else .{ win32.BM_SETIMAGE, win32.BM_GETIMAGE };
        const old = win32.SendMessageW(w, set, @backingInt(kind), @bitCast(@intFromPtr(image)));
        freeImage(icon, @ptrFromInt(@as(usize, @bitCast(old))));
        // a static control shows a copy of a bitmap with alpha, given back
        // by the next STM_SETIMAGE; the original is ours to let go of
        const shown = win32.SendMessageW(w, get, @backingInt(kind), 0);
        if (image != null and @as(usize, @bitCast(shown)) != @intFromPtr(image)) freeImage(icon, image);
    }
}

/// The image of the resource `name` for the control `window` of `kind`
fn loadImage(instance: ?win32.HINSTANCE, name: [:0]const u16, kind: Kind, window: win32.HWND, icon: bool, dpi: u32) ?win32.HANDLE {
    const image_type = if (icon) win32.IMAGE_ICON else win32.IMAGE_BITMAP;
    if (kind == .picture) {
        var rect: win32.RECT = undefined;
        _ = win32.GetClientRect(window, &rect);
        return win32.LoadImageW(instance, name.ptr, image_type, rect.right, rect.bottom, .{});
    }
    if (icon) return win32.LoadImageW(instance, name.ptr, image_type, win32.GetSystemMetricsForDpi(win32.SM_CXSMICON, dpi), win32.GetSystemMetricsForDpi(win32.SM_CYSMICON, dpi), .{});
    const image = win32.LoadImageW(instance, name.ptr, image_type, 0, 0, .{}) orelse return null;
    var bitmap: win32.BITMAP = undefined;
    if (dpi == 96 or win32.GetObjectW(@ptrCast(image), @sizeOf(win32.BITMAP), &bitmap) == 0) return image;
    return win32.CopyImage(image, image_type, scale(bitmap.bmWidth, dpi), scale(bitmap.bmHeight, dpi), win32.LR_COPYDELETEORG);
}

fn freeImage(icon: bool, image: ?win32.HANDLE) void {
    const handle = image orelse return;
    if (icon) {
        _ = win32.DestroyIcon(@ptrCast(handle));
    } else _ = win32.DeleteObject(@ptrCast(handle));
}

/// Follows a change of the window's DPI: makes the font again, places the
/// controls for the new DPI and takes the rectangle Windows suggests
fn rescale(form: *Instance, dpi: u32, suggested: *const win32.RECT) void {
    const made = makeFont(dpi);
    const windows = form.controls[0..form.desc.controls.len];
    for (form.desc.controls, windows) |*row, hwnd| {
        _ = win32.SendMessageW(hwnd, win32.WM_SETFONT, @intFromPtr(made), 1);
        _ = win32.SetWindowPos(hwnd, null, scale(row.x, dpi), scale(row.y, dpi), scale(row.width, dpi), scale(row.height, dpi), .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    }
    if (form.font) |old| _ = win32.DeleteObject(old);
    form.font = made;
    _ = win32.SetWindowPos(form.hwnd, null, suggested.left, suggested.top, suggested.right - suggested.left, suggested.bottom - suggested.top, .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    layOut(form);
}

/// Has each status bar place itself along the bottom of the form, across it,
/// and puts the anchored and docked controls where the client area's size has them
fn layOut(form: *const Instance) void {
    const hwnd = form.hwnd orelse return;
    const windows = form.controls[0..form.desc.controls.len];
    var bottom: i32 = 0;
    for (form.desc.controls, windows) |*row, window| {
        if (row.kind != .statusbar) continue;
        _ = win32.SendMessageW(window, win32.WM_SIZE, 0, 0);
        var r: win32.RECT = undefined;
        if (!row.hidden and win32.GetWindowRect(window, &r) != 0) bottom += r.bottom - r.top;
    }
    var client: win32.RECT = undefined;
    if (win32.GetClientRect(hwnd, &client) == 0) return;
    const dpi = win32.GetDpiForWindow(hwnd);
    const dx = client.right - scale(form.desc.width, dpi);
    const dy = client.bottom - scale(form.desc.height, dpi);
    // x, y, width and height
    var room = [4]i32{ 0, 0, client.right, @max(client.bottom - bottom, 0) };
    for (form.desc.controls, windows) |*row, window| {
        if (row.kind == .statusbar or (row.dock == .none and std.meta.eql(row.anchor, Anchor{}))) continue;
        var r = [4]i32{ scale(row.x, dpi), scale(row.y, dpi), scale(row.width, dpi), scale(row.height, dpi) };
        if (row.dock != .none) docked(&room, &r, row.dock) else anchored(&r, row.anchor, dx, dy);
        _ = win32.SetWindowPos(window, null, r[0], r[1], r[2], r[3], .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    }
}

/// Moves or stretches `r` (x, y, width, height), designed for a client
/// area `dx` narrower and `dy` shorter, as `anchor` keeps it
fn anchored(r: *[4]i32, anchor: Anchor, dx: i32, dy: i32) void {
    along(r, 0, anchor.left or (!anchor.right and !anchor.none), anchor.right, dx);
    along(r, 1, anchor.top or (!anchor.bottom and !anchor.none), anchor.bottom, dy);
}

/// One axis of `anchored`: 0 across, 1 down
fn along(r: *[4]i32, axis: usize, start: bool, end: bool, delta: i32) void {
    if (start and end) {
        r[axis + 2] = @max(r[axis + 2] + delta, 0);
    } else if (end) {
        r[axis] += delta;
    } else if (!start) {
        r[axis] += @divTrunc(delta, 2);
    }
}

/// Puts `r` (x, y, width, height) at `dock` in `room`, which gives up that place
fn docked(room: *[4]i32, r: *[4]i32, dock: Dock) void {
    switch (dock) {
        .none => {},
        .fill => {
            r.* = room.*;
            room[2] = 0;
            room[3] = 0;
        },
        .top, .bottom => {
            const h = @min(r[3], room[3]);
            r.* = .{ room[0], if (dock == .top) room[1] else room[1] + room[3] - h, room[2], h };
            if (dock == .top) room[1] += h;
            room[3] -= h;
        },
        .left, .right => {
            const w = @min(r[2], room[2]);
            r.* = .{ if (dock == .left) room[0] else room[0] + room[2] - w, room[1], w, room[3] };
            if (dock == .left) room[0] += w;
            room[2] -= w;
        },
    }
}

/// Keeps the window no smaller than the form's minimum client area
fn minimum(form: *const Instance, limits: *win32.MINMAXINFO) void {
    const desc = form.desc;
    if (desc.min_width <= 0 and desc.min_height <= 0) return;
    const dpi = win32.GetDpiForWindow(form.hwnd);
    var rect: win32.RECT = .{ .left = 0, .top = 0, .right = scale(desc.min_width, dpi), .bottom = scale(desc.min_height, dpi) };
    _ = win32.AdjustWindowRectExForDpi(&rect, window_style, @intFromBool(win32.GetMenu(form.hwnd) != null), window_ex_style, dpi);
    if (desc.min_width > 0) limits.ptMinTrackSize.x = rect.right - rect.left;
    if (desc.min_height > 0) limits.ptMinTrackSize.y = rect.bottom - rect.top;
}

/// Each key's Win32 code and its name as a menu shows it, in `Key`'s order from `a`
const key_table: [@typeInfo(Key).@"enum".field_names.len - 1]struct { win32.VIRTUAL_KEY, []const u8 } = .{
    .{ .A, "A" },          .{ .B, "B" },            .{ .C, "C" },         .{ .D, "D" },        .{ .E, "E" },         .{ .F, "F" },
    .{ .G, "G" },          .{ .H, "H" },            .{ .I, "I" },         .{ .J, "J" },        .{ .K, "K" },         .{ .L, "L" },
    .{ .M, "M" },          .{ .N, "N" },            .{ .O, "O" },         .{ .P, "P" },        .{ .Q, "Q" },         .{ .R, "R" },
    .{ .S, "S" },          .{ .T, "T" },            .{ .U, "U" },         .{ .V, "V" },        .{ .W, "W" },         .{ .X, "X" },
    .{ .Y, "Y" },          .{ .Z, "Z" },            .{ .@"0", "0" },      .{ .@"1", "1" },     .{ .@"2", "2" },      .{ .@"3", "3" },
    .{ .@"4", "4" },       .{ .@"5", "5" },         .{ .@"6", "6" },      .{ .@"7", "7" },     .{ .@"8", "8" },      .{ .@"9", "9" },
    .{ .F1, "F1" },        .{ .F2, "F2" },          .{ .F3, "F3" },       .{ .F4, "F4" },      .{ .F5, "F5" },       .{ .F6, "F6" },
    .{ .F7, "F7" },        .{ .F8, "F8" },          .{ .F9, "F9" },       .{ .F10, "F10" },    .{ .F11, "F11" },     .{ .F12, "F12" },
    .{ .F13, "F13" },      .{ .F14, "F14" },        .{ .F15, "F15" },     .{ .F16, "F16" },    .{ .F17, "F17" },     .{ .F18, "F18" },
    .{ .F19, "F19" },      .{ .F20, "F20" },        .{ .F21, "F21" },     .{ .F22, "F22" },    .{ .F23, "F23" },     .{ .F24, "F24" },
    .{ .INSERT, "Ins" },   .{ .DELETE, "Del" },     .{ .HOME, "Home" },   .{ .END, "End" },    .{ .PRIOR, "PgUp" },  .{ .NEXT, "PgDn" },
    .{ .LEFT, "Left" },    .{ .UP, "Up" },          .{ .RIGHT, "Right" }, .{ .DOWN, "Down" },  .{ .SPACE, "Space" }, .{ .RETURN, "Enter" },
    .{ .ESCAPE, "Esc" },   .{ .BACK, "Backspace" }, .{ .TAB, "Tab" },     .{ .OEM_PLUS, "+" }, .{ .OEM_MINUS, "-" }, .{ .OEM_COMMA, "," },
    .{ .OEM_PERIOD, "." },
};

/// The accelerator table of the menu's shortcuts, or null when it has none
fn makeAccelerators(items: []const MenuItem) error{ CreateFailed, MenuTooLarge }!?win32.HACCEL {
    var table: [max_shortcuts]win32.ACCEL = undefined;
    var len: usize = 0;
    var next: usize = 0;
    try shortcuts(items, &table, &len, &next);
    if (len == 0) return null;
    return win32.CreateAcceleratorTableW(&table, @intCast(len)) orelse error.CreateFailed;
}

/// Adds the shortcuts of `items` to `table`; `next` counts the items, depth first, for their IDs
fn shortcuts(items: []const MenuItem, table: *[max_shortcuts]win32.ACCEL, len: *usize, next: *usize) error{MenuTooLarge}!void {
    for (items) |*item| {
        const id = std.math.cast(u16, first_menu_id + next.*) orelse return error.MenuTooLarge;
        next.* += 1;
        const shortcut = item.shortcut;
        if (shortcut.key != .none) {
            if (len.* == table.len) return error.MenuTooLarge;
            var flags = bits(win32.FVIRTKEY);
            if (shortcut.ctrl) flags |= bits(win32.FCONTROL);
            if (shortcut.shift) flags |= bits(win32.FSHIFT);
            if (shortcut.alt) flags |= bits(win32.FALT);
            table[len.*] = .{ .fVirt = @bitCast(@as(u8, @intCast(flags))), .key = @backingInt(key_table[@backingInt(shortcut.key) - 1][0]), .cmd = id };
            len.* += 1;
        }
        try shortcuts(item.items, table, len, next);
    }
}

/// The form's menu bar, or null when it has none
fn makeMenu(items: []const MenuItem) error{ CreateFailed, TextTooLong, InvalidUtf8 }!?win32.HMENU {
    if (items.len == 0) return null;
    const bar = win32.CreateMenu() orelse return error.CreateFailed;
    var next: usize = 0;
    fillMenu(bar, items, &next) catch |err| {
        _ = win32.DestroyMenu(bar);
        return err;
    };
    return bar;
}

/// Adds `items` to `menu`; `next` counts the items, depth first, for their IDs
fn fillMenu(menu: win32.HMENU, items: []const MenuItem, next: *usize) error{ CreateFailed, TextTooLong, InvalidUtf8 }!void {
    for (items) |*item| {
        const id = first_menu_id + next.*;
        next.* += 1;
        if (item.separator) {
            if (win32.AppendMenuW(menu, win32.MF_SEPARATOR, 0, null) == 0) return error.CreateFailed;
            continue;
        }
        var buf: [max_text:0]u16 = undefined;
        const text = try menuLabel(&buf, item.text, item.letter, item.shortcut);
        if (item.items.len == 0) {
            if (win32.AppendMenuW(menu, win32.MF_STRING, id, text) == 0) return error.CreateFailed;
            continue;
        }
        const sub = win32.CreatePopupMenu() orelse return error.CreateFailed;
        fillMenu(sub, item.items, next) catch |err| {
            _ = win32.DestroyMenu(sub);
            return err;
        };
        if (win32.AppendMenuW(menu, win32.MF_POPUP, @intFromPtr(sub), text) == 0) {
            _ = win32.DestroyMenu(sub);
            return error.CreateFailed;
        }
    }
}

/// The item that is `target`th of `items`, depth first, counting from `next`
fn menuItem(items: []const MenuItem, target: usize, next: *usize) ?*const MenuItem {
    for (items) |*item| {
        if (next.* == target) return item;
        next.* += 1;
        if (menuItem(item.items, target, next)) |found| return found;
    }
    return null;
}

/// A menu item's text as Windows takes it, in `buf`: `&` before `letter`
/// where a word begins with it, else at its first place, each `&` of the
/// text doubled, and the shortcut after a tab
fn menuLabel(buf: *[max_text:0]u16, text: []const u8, letter: u8, shortcut: Shortcut) error{ TextTooLong, InvalidUtf8 }![*:0]const u16 {
    const at = markAt(text, letter);
    var marked: [max_text]u8 = undefined;
    var len: usize = 0;
    for (text, 0..) |c, i| {
        const extra: usize = if (i == at or c == '&') 1 else 0;
        if (len + extra + 1 > marked.len) return error.TextTooLong;
        if (extra == 1) {
            marked[len] = '&';
            len += 1;
        }
        marked[len] = c;
        len += 1;
    }
    if (shortcut.key != .none) {
        const parts = [_][]const u8{ "\t", if (shortcut.ctrl) "Ctrl+" else "", if (shortcut.shift) "Shift+" else "", if (shortcut.alt) "Alt+" else "", key_table[@backingInt(shortcut.key) - 1][1] };
        for (parts) |part| {
            if (len + part.len > marked.len) return error.TextTooLong;
            @memcpy(marked[len..][0..part.len], part);
            len += part.len;
        }
    }
    return wide(buf, marked[0..len]);
}

/// Where the `&` before `letter` goes in `text`, before any tab
fn markAt(text: []const u8, letter: u8) ?usize {
    if (letter == 0) return null;
    const end = std.mem.findScalar(u8, text, '\t') orelse text.len;
    var first: ?usize = null;
    for (text[0..end], 0..) |c, i| {
        if (std.ascii.toLower(c) != std.ascii.toLower(letter)) continue;
        if (i == 0 or text[i - 1] == ' ') return i;
        if (first == null) first = i;
    }
    return first;
}

/// The handler the row at `index` names for the notification `code`, if any
fn handler(form: *const Instance, index: usize, code: u32) ?Handler {
    if (index >= form.desc.controls.len) return null;
    const row = &form.desc.controls[index];
    const kind = info(row.kind);
    if (kind.click == code) return row.click;
    if (kind.change == code) return row.change;
    if (kind.select == code) return row.select;
    if (kind.double_click == code) return row.double_click;
    if (kind.got_focus == code) return row.got_focus;
    if (kind.lost_focus == code) return row.lost_focus;
    return null;
}

/// The handler that a WM_NOTIFY from a control, whose header `lparam` points
/// to, calls for, if any
fn notified(form: *const Instance, lparam: win32.LPARAM) ?Handler {
    const header: *const win32.NMHDR = @ptrFromInt(@as(usize, @bitCast(lparam)));
    if (header.idFrom < first_id or header.idFrom - first_id >= form.desc.controls.len) return null;
    const row = &form.desc.controls[header.idFrom - first_id];
    const code = header.code;
    return switch (row.kind) {
        .datepicker => if (code == commctrl.DTN_DATETIMECHANGE) row.change else null,
        .listview => if (code == commctrl.NM_DBLCLK) row.double_click else if (code == commctrl.LVN_ITEMCHANGED and selectionChanged(lparam)) row.select else null,
        .treeview => if (code == commctrl.NM_DBLCLK) row.double_click else if (code == commctrl.TVN_SELCHANGEDW) row.select else null,
        .tabs => if (code == commctrl.TCN_SELCHANGE) tabbed: {
            showPage(form, header.idFrom - first_id);
            break :tabbed row.select;
        } else null,
        else => null,
    };
}

/// Whether the change a list view's LVN_ITEMCHANGED tells of selected or deselected the item
fn selectionChanged(lparam: win32.LPARAM) bool {
    const change: *const win32.NMLISTVIEW = @ptrFromInt(@as(usize, @bitCast(lparam)));
    return (change.uNewState ^ change.uOldState) & bits(win32.LVIS_SELECTED) != 0;
}

/// The handler of a slider's `change`, when `lparam`, from WM_HSCROLL, is a
/// slider that moved
fn slid(form: *const Instance, lparam: win32.LPARAM, code: u16) ?Handler {
    // every move ends with TB_ENDTRACK, which is not one more
    if (lparam == 0 or code == win32.TB_ENDTRACK) return null;
    const id = win32.GetDlgCtrlID(@ptrFromInt(@as(usize, @bitCast(lparam))));
    if (id < first_id or id - first_id >= form.desc.controls.len) return null;
    const row = &form.desc.controls[@intCast(id - first_id)];
    return if (row.kind == .slider) row.change else null;
}

/// Hands a message to the form it is for: a control's key handlers, a menu
/// item's shortcut, the Tab and arrow keys and a label's & letter by the
/// rows' order, which is not the dialog manager's (the last row is on top),
/// and the other keys of a dialog; then to its window
fn dispatch(msg: *win32.MSG) void {
    if (formOf(msg.hwnd)) |form| {
        if (form.keyed(msg)) return;
        if (form.accel != null and win32.TranslateAcceleratorW(form.hwnd, form.accel, msg) != 0) return;
        if (form.tab(msg)) return;
        if (form.arrow(msg)) return;
        if (form.labelKey(msg)) return;
        if (win32.IsDialogMessageW(form.hwnd, msg) != 0) return;
    }
    _ = win32.TranslateMessage(msg);
    _ = win32.DispatchMessageW(msg);
}

/// The form whose window is `hwnd` or holds it, if it is one of these forms
fn formOf(hwnd: ?win32.HWND) ?*Instance {
    const root = win32.GetAncestor(hwnd orelse return null, win32.GA_ROOT) orelse return null;
    var name: [16]u16 = undefined;
    const len = win32.GetClassNameW(root, @ptrCast(&name), name.len);
    if (!std.mem.eql(u16, name[0..@intCast(@max(len, 0))], class_name)) return null;
    return @ptrFromInt(@as(usize, @bitCast(win32.GetWindowLongPtrW(root, win32.GWLP_USERDATA))));
}

fn enableOwner(form: *const Instance) void {
    const owner = form.owner orelse return;
    _ = win32.EnableWindow(owner.hwnd, 1);
}

fn proc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    const stored: ?*Instance = @ptrFromInt(@as(usize, @bitCast(win32.GetWindowLongPtrW(hwnd, win32.GWLP_USERDATA))));
    const found = if (message == win32.WM_NCCREATE) created: {
        const params: *const win32.CREATESTRUCTW = @ptrFromInt(@as(usize, @bitCast(lparam)));
        const made: *Instance = @ptrCast(@alignCast(params.lpCreateParams orelse break :created stored));
        made.hwnd = hwnd;
        open_forms += 1;
        _ = win32.SetWindowLongPtrW(hwnd, win32.GWLP_USERDATA, @bitCast(@intFromPtr(made)));
        break :created made;
    } else stored;
    const form = found orelse return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    // a text box tells of the text it is made with
    if (!form.made and (message == win32.WM_COMMAND or message == win32.WM_NOTIFY or message == win32.WM_HSCROLL)) return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    switch (message) {
        win32.WM_CREATE => {
            if (!controls(form)) return -1;
            setIcons(form, win32.GetDpiForWindow(hwnd));
            // a window made hidden has no WM_SIZE until it is shown
            layOut(form);
            setImages(form, win32.GetDpiForWindow(hwnd));
            form.made = true;
            return 0;
        },
        win32.WM_COMMAND => {
            const id: u16 = @truncate(wparam);
            const code: u16 = @truncate(wparam >> 16);
            // Escape in a modal form, as in a dialog box
            if (form.modal and lparam == 0 and id == @backingInt(win32.IDCANCEL)) {
                if (form.mayClose()) form.close(0);
                return 0;
            }
            // from the menu, or a shortcut (code 1)
            if (lparam == 0 and code <= 1 and id >= first_menu_id) {
                var next: usize = 0;
                const item = menuItem(form.desc.menu, id - first_menu_id, &next) orelse return 0;
                if (item.click) |click| click(form);
                return 0;
            }
            if (id >= first_id) {
                const place = id - first_id;
                if (code == win32.BN_CLICKED and place < form.desc.controls.len and form.desc.controls[place].kind == .radio) checkRadio(form, place);
                if (handler(form, place, code)) |handle| {
                    handle(form);
                    return 0;
                }
            }
        },
        // IsDialogMessage asks which button Enter presses
        win32.DM_GETDEFID => if (enterButton(form)) |i| {
            return @intCast((win32.DC_HASDEFID << 16) | (first_id + i));
        },
        // the window has the focus as the form is activated or restored, or
        // as the control that had it is hidden: the control that had it
        // takes it back, or else the first
        win32.WM_ACTIVATE => {
            const focus = win32.GetFocus();
            if (@as(u16, @truncate(wparam)) == win32.WA_INACTIVE and win32.IsChild(hwnd, focus) != 0) form.focus = focus;
        },
        win32.WM_SETFOCUS => if (form.made) {
            const lost: ?win32.HWND = @ptrFromInt(wparam);
            const had = form.focus orelse lost;
            form.focus = null;
            const back = if (had) |h| win32.IsChild(hwnd, h) != 0 and usable(h, 0) else false;
            if (if (back) had else form.nextTabStop(null, false)) |focus| giveFocus(form, focus);
            return 0;
        },
        win32.WM_DPICHANGED => {
            rescale(form, @as(u16, @truncate(wparam)), @ptrFromInt(@as(usize, @bitCast(lparam))));
            setIcons(form, @as(u16, @truncate(wparam)));
            setImages(form, @as(u16, @truncate(wparam)));
            return 0;
        },
        win32.WM_NOTIFY => if (notified(form, lparam)) |handle| {
            handle(form);
            return 0;
        },
        win32.WM_HSCROLL => if (slid(form, lparam, @truncate(wparam))) |handle| {
            handle(form);
            return 0;
        },
        // a control on a page is drawn on the page, not on the form
        win32.WM_CTLCOLORSTATIC, win32.WM_CTLCOLORBTN => {
            const own = win32.DefWindowProcW(hwnd, message, wparam, lparam);
            const page = pageBrush(form, @ptrFromInt(wparam), @ptrFromInt(@as(usize, @bitCast(lparam)))) orelse return own;
            return @bitCast(@intFromPtr(page));
        },
        // a tab control has the form paint what is behind its tabs, in its own `dc`
        win32.WM_ERASEBKGND, win32.WM_PRINTCLIENT => {
            const dc: ?win32.HDC = @ptrFromInt(wparam);
            const from = win32.WindowFromDC(dc);
            if (from != null and from != hwnd) if (pageBrush(form, dc, from)) |page| {
                var r: win32.RECT = undefined;
                _ = win32.GetClipBox(dc, &r);
                _ = win32.FillRect(dc, &r, page);
                return 1;
            };
        },
        win32.WM_SIZE => {
            layOut(form);
            if (form.desc.resize) |resize| {
                if (win32.IsWindowVisible(hwnd) != 0) resize(form);
            }
        },
        win32.WM_GETMINMAXINFO => {
            minimum(form, @ptrFromInt(@as(usize, @bitCast(lparam))));
            return 0;
        },
        win32.WM_DESTROY => {
            setIcons(form, 0);
            setImages(form, 0);
            if (form.font) |font| _ = win32.DeleteObject(font);
            form.font = null;
            if (form.accel) |accel| _ = win32.DestroyAcceleratorTable(accel);
            form.accel = null;
            form.hwnd = null;
            form.made = false;
            form.focus = null;
            open_forms -= 1;
            if (open_forms == 0) win32.PostQuitMessage(0);
            return 0;
        },
        // the close box or Alt+F4: a modal form's owner takes input again first (see `close`)
        win32.WM_CLOSE => {
            if (!form.mayClose()) return 0;
            if (form.modal) enableOwner(form);
        },
        else => {},
    }
    return win32.DefWindowProcW(hwnd, message, wparam, lparam);
}
