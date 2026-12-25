//! The standard Zig file at run time, on forms that are made and never
//! shown: the window procedure gets the messages Windows would send, and
//! the test reads back what the form did. The standard file's SetFocus activates
//! a form that is not shown too, so they are made on a desktop of the test's
//! own, and each test checks none has the foreground.

const std = @import("std");
const rstd = @import("rstd");
const win32 = rstd.win32.everything;

const foreground = @import("foreground.zig");
const riptide_form = @import("riptide_form");

const testing = std.testing;
const Instance = riptide_form.Instance;

const Control = enum { name, ok, cancel, slider, date, list, note, status };

/// How often each handler was called; the form's `user` points to one
const Log = struct { load: u32 = 0, resize: u32 = 0, click: u32 = 0, change: u32 = 0, slid: u32 = 0, picked: u32 = 0, select: u32 = 0, double_click: u32 = 0, menu: u32 = 0, keys: u32 = 0, characters: u32 = 0, asked_close: u32 = 0 };

fn logOf(form: *Instance) *Log {
    return @ptrCast(@alignCast(form.user orelse @panic("the test's form has no log")));
}
fn loaded(form: *Instance) void {
    logOf(form).load += 1;
}
fn resized(form: *Instance) void {
    logOf(form).resize += 1;
}
fn clicked(form: *Instance) void {
    logOf(form).click += 1;
}
fn changed(form: *Instance) void {
    logOf(form).change += 1;
}
fn slid(form: *Instance) void {
    logOf(form).slid += 1;
}
fn picked(form: *Instance) void {
    logOf(form).picked += 1;
}
fn selected(form: *Instance) void {
    logOf(form).select += 1;
}
fn doubled(form: *Instance) void {
    logOf(form).double_click += 1;
}
fn chose(form: *Instance) void {
    logOf(form).menu += 1;
}
/// Takes the first Delete, so the text box does not see it
fn pressed(form: *Instance, key: u16) bool {
    const log = logOf(form);
    log.keys += 1;
    return key == @backingInt(win32.VK_DELETE) and log.keys == 1;
}
/// Takes an x, so the text box does not see it
fn typed(form: *Instance, character: u16) bool {
    logOf(form).characters += 1;
    return character == 'x';
}
/// Refuses the first time it is asked
fn mayClose(form: *Instance) bool {
    const log = logOf(form);
    log.asked_close += 1;
    return log.asked_close > 1;
}

const desc: riptide_form.Form = .{
    .title = "standard test",
    .width = 400,
    .height = 300,
    .min_width = 200,
    .min_height = 150,
    .load = loaded,
    .resize = resized,
    .menu = &.{
        .{ .text = "File", .letter = 'F', .items = &.{
            .{ .text = "Open & save", .letter = 's', .shortcut = .{ .key = .s, .ctrl = true }, .click = chose },
            .{ .separator = true },
            .{ .text = "More", .items = &.{
                .{ .text = "Deeper", .letter = 'D', .shortcut = .{ .key = .f5, .shift = true, .alt = true }, .click = chose },
            } },
        } },
        .{ .text = "Help", .letter = 'H', .click = chose },
    },
    .controls = &.{
        .{ .kind = .textbox, .x = 10, .y = 12, .width = 120, .height = 23, .change = changed },
        .{ .kind = .button, .text = "OK", .x = 10, .y = 44, .width = 80, .height = 26, .default_button = true, .click = clicked },
        .{ .kind = .button, .text = "Cancel", .x = 100, .y = 44, .width = 80, .height = 26, .disabled = true, .click = clicked },
        .{ .kind = .slider, .x = 10, .y = 80, .width = 160, .height = 30, .change = slid },
        .{ .kind = .datepicker, .x = 10, .y = 120, .width = 160, .height = 23, .change = picked },
        .{ .kind = .listview, .x = 200, .y = 12, .width = 180, .height = 120, .select = selected, .double_click = doubled },
        .{ .kind = .label, .text = "hidden", .x = 200, .y = 150, .width = 80, .height = 20, .hidden = true },
        .{ .kind = .statusbar, .text = "Ready", .x = 0, .y = 278, .width = 400, .height = 22 },
    },
    .tab_order = riptide_form.tabOrder(Control, &.{ .slider, .ok, .name, .cancel, .date, .list, .note, .status }),
};

/// A form made from `form_desc` and never shown, with its log
const Made = struct {
    controls: [16]?win32.HWND = @splat(null),
    form: Instance,
    log: Log = .{},

    /// Makes it in place, since the window keeps a pointer to the instance
    fn make(self: *Made, form_desc: *const riptide_form.Form) !void {
        try foreground.leave();
        self.* = .{ .form = .{ .desc = form_desc, .controls = undefined } };
        self.form.controls = &self.controls;
        self.form.user = &self.log;
        try self.form.create(win32.GetModuleHandleW(null), win32.SW_HIDE);
    }

    /// Checks the window did not take the foreground, destroys it, and
    /// handles what its thread was sent. Returns whether it saw the WM_QUIT
    /// that closing the form posts.
    fn done(self: *Made) !bool {
        try testing.expect(!foreground.has());
        if (self.form.hwnd) |hwnd| _ = win32.DestroyWindow(hwnd);
        return drain();
    }

    fn window(self: *const Made, which: Control) win32.HWND {
        return self.form.control(which) orelse @panic("the test's control was not made");
    }

    fn send(self: *const Made, message: u32, wparam: usize, lparam: isize) isize {
        return win32.SendMessageW(self.form.hwnd, message, wparam, lparam);
    }

    /// Sends WM_COMMAND as the control `which` sends `code`
    fn command(self: *const Made, which: Control, code: u32) void {
        const id: usize = @intCast(win32.GetDlgCtrlID(self.window(which)));
        _ = self.send(win32.WM_COMMAND, (@as(usize, code) << 16) | id, @bitCast(@intFromPtr(self.window(which))));
    }

    /// Sends WM_NOTIFY as the control `which` sends `header`'s code
    fn notify(self: *const Made, which: Control, header: *win32.NMHDR) void {
        header.hwndFrom = self.window(which);
        header.idFrom = @intCast(win32.GetDlgCtrlID(self.window(which)));
        _ = self.send(win32.WM_NOTIFY, header.idFrom, @bitCast(@intFromPtr(header)));
    }

    /// The control's rectangle in the form's client area
    fn place(self: *const Made, which: Control) win32.RECT {
        var rect: win32.RECT = undefined;
        _ = win32.GetWindowRect(self.window(which), &rect);
        _ = win32.MapWindowPoints(null, self.form.hwnd, @ptrCast(&rect), 2);
        return rect;
    }
};

/// Handles the messages waiting for this thread; returns whether WM_QUIT was among them
fn drain() bool {
    var quit = false;
    var msg: win32.MSG = undefined;
    while (win32.PeekMessageW(&msg, null, 0, 0, win32.PM_REMOVE) != 0) {
        if (msg.message == win32.WM_QUIT) {
            quit = true;
        } else _ = win32.DispatchMessageW(&msg);
    }
    return quit;
}

/// What a dialog of the tests does when it is made, and what it saw
const Asked = struct { escape: bool = false, quit: bool = false, owner_disabled: bool = false };

fn askedOf(form: *Instance) *Asked {
    return @ptrCast(@alignCast(form.user orelse @panic("the test's dialog has no state")));
}

/// Posts what ends the dialog: a click of its button, Escape, or a quit
fn ask(form: *Instance) void {
    const asked = askedOf(form);
    if (asked.quit) return win32.PostQuitMessage(5);
    if (asked.escape) {
        _ = win32.PostMessageW(form.hwnd, win32.WM_COMMAND, @backingInt(win32.IDCANCEL), 0);
        return;
    }
    const button = form.controls[0] orelse @panic("the dialog's button was not made");
    _ = win32.PostMessageW(form.hwnd, win32.WM_COMMAND, @as(usize, @intCast(win32.GetDlgCtrlID(button))), @bitCast(@intFromPtr(button)));
}

fn answer(form: *Instance) void {
    const owner = form.owner orelse @panic("the dialog has no owner");
    askedOf(form).owner_disabled = win32.IsWindowEnabled(owner.hwnd) == 0;
    form.close(7);
}

const dialog_desc: riptide_form.Form = .{
    .title = "dialog",
    .width = 200,
    .height = 100,
    .load = ask,
    .controls = &.{.{ .kind = .button, .text = "Yes", .x = 10, .y = 10, .width = 80, .height = 26, .click = answer }},
};

/// Shows a dialog of `owner`, made hidden, that does what `asked` says; returns its result
fn showDialog(owner: *Instance, asked: *Asked, dialog: *Instance) !i32 {
    dialog.* = .{ .desc = &dialog_desc, .controls = dialog.controls, .user = asked };
    return dialog.showModal(win32.GetModuleHandleW(null), owner, win32.SW_HIDE);
}

fn scaled(value: i32, dpi: u32) i32 {
    return win32.MulDiv(value, @intCast(dpi), 96);
}

/// The height of the font of a control that keeps the one it is given
fn fontHeight(hwnd: win32.HWND) i32 {
    const font: ?win32.HGDIOBJ = @ptrFromInt(@as(usize, @bitCast(win32.SendMessageW(hwnd, win32.WM_GETFONT, 0, 0))));
    var logfont: win32.LOGFONTW = undefined;
    if (win32.GetObjectW(font, @sizeOf(win32.LOGFONTW), &logfont) == 0) return 0;
    return logfont.lfHeight;
}

test "a form made hidden calls load, takes no focus and is not shown" {
    var made: Made = undefined;
    try made.make(&desc);
    try testing.expectEqual(1, made.log.load);
    try testing.expectEqual(0, made.log.resize);
    try testing.expect(win32.IsWindowVisible(made.form.hwnd) == 0);
    const focus = win32.GetFocus();
    for (made.controls) |c| try testing.expect(focus == null or focus != c);
    for (desc.controls, made.controls[0..desc.controls.len]) |*row, c| {
        const window = c orelse return error.TestControlNotMade;
        const style: u32 = @bitCast(win32.GetWindowLongW(window, win32.GWL_STYLE));
        try testing.expectEqual(!row.hidden, style & @as(u32, @bitCast(win32.WS_VISIBLE)) != 0);
        try testing.expectEqual(row.disabled, style & @as(u32, @bitCast(win32.WS_DISABLED)) != 0);
    }
    // a hidden form is not resized for its handler
    _ = made.send(win32.WM_SIZE, 0, (200 << 16) | 300);
    try testing.expectEqual(0, made.log.resize);
    _ = try made.done();
}

test "the controls' events call the handlers their rows name" {
    var made: Made = undefined;
    try made.make(&desc);
    made.command(.ok, win32.BN_CLICKED);
    try testing.expectEqual(1, made.log.click);
    // an event the row has no handler for does nothing
    made.command(.ok, win32.BN_SETFOCUS);
    made.command(.name, win32.EN_CHANGE);
    try testing.expectEqual(1, made.log.click);
    try testing.expectEqual(1, made.log.change);

    // a slider's moves, but not the end of one
    _ = made.send(win32.WM_HSCROLL, win32.TB_THUMBTRACK, @bitCast(@intFromPtr(made.window(.slider))));
    _ = made.send(win32.WM_HSCROLL, win32.TB_ENDTRACK, @bitCast(@intFromPtr(made.window(.slider))));
    try testing.expectEqual(1, made.log.slid);

    // the common controls' notifications
    var header: win32.NMHDR = .{ .hwndFrom = null, .idFrom = 0, .code = @bitCast(@as(i32, -759)) };
    const picked_before = made.log.picked;
    made.notify(.date, &header);
    try testing.expectEqual(picked_before + 1, made.log.picked);
    var change: win32.NMLISTVIEW = std.mem.zeroes(win32.NMLISTVIEW);
    change.hdr.code = @bitCast(@as(i32, -101));
    change.uNewState = @bitCast(win32.LVIS_SELECTED);
    made.notify(.list, &change.hdr);
    try testing.expectEqual(1, made.log.select);
    // a change that is not of the selection
    change.uNewState = @bitCast(win32.LVIS_FOCUSED);
    made.notify(.list, &change.hdr);
    try testing.expectEqual(1, made.log.select);
    header.code = @bitCast(@as(i32, -3));
    made.notify(.list, &header);
    try testing.expectEqual(1, made.log.double_click);

    // Enter's button
    const id: u32 = @intCast(win32.GetDlgCtrlID(made.window(.ok)));
    try testing.expectEqual(@as(isize, @intCast((win32.DC_HASDEFID << 16) | id)), made.send(win32.DM_GETDEFID, 0, 0));
    _ = try made.done();
}

test "a DPI change places the controls, makes the font and takes the suggested rectangle" {
    var made: Made = undefined;
    try made.make(&desc);
    for ([_]u32{ 192, 120, 96 }) |dpi| {
        // far off any screen and larger than the form's minimum; Windows keeps a
        // window no larger than the screen allows (see `placed`)
        var suggested: win32.RECT = .{ .left = -30000, .top = -30000, .right = -30000 + scaled(260, dpi), .bottom = -30000 + scaled(240, dpi) };
        _ = made.send(win32.WM_DPICHANGED, (@as(usize, dpi) << 16) | dpi, @bitCast(@intFromPtr(&suggested)));
        var rect: win32.RECT = undefined;
        _ = win32.GetWindowRect(made.form.hwnd, &rect);
        try testing.expectEqual(placed(made.form.hwnd, suggested), rect);
        for (desc.controls, std.enums.values(Control)) |*row, which| {
            if (row.kind == .statusbar) continue;
            const at = made.place(which);
            try testing.expectEqual(scaled(row.x, dpi), at.left);
            try testing.expectEqual(scaled(row.y, dpi), at.top);
            // a combo box would size its own height; this form has none
            try testing.expectEqual(scaled(row.width, dpi), at.right - at.left);
            try testing.expectEqual(scaled(row.height, dpi), at.bottom - at.top);
        }
        try testing.expectEqual(-win32.MulDiv(9, @intCast(dpi), 72), fontHeight(made.window(.name)));
        try testing.expectEqual(-win32.MulDiv(9, @intCast(dpi), 72), fontHeight(made.window(.ok)));
        try expectAlongBottom(&made);
    }
    _ = try made.done();
}

/// Where Windows puts a window asked to take `rect`: at its corner, no
/// larger than the largest window the screen allows (`SM_CXMAXTRACK`)
fn placed(hwnd: ?win32.HWND, rect: win32.RECT) win32.RECT {
    const dpi = win32.GetDpiForWindow(hwnd);
    const most_x = win32.GetSystemMetricsForDpi(win32.SM_CXMAXTRACK, dpi);
    const most_y = win32.GetSystemMetricsForDpi(win32.SM_CYMAXTRACK, dpi);
    return .{ .left = rect.left, .top = rect.top, .right = rect.left + @min(rect.right - rect.left, most_x), .bottom = rect.top + @min(rect.bottom - rect.top, most_y) };
}

/// Expects the status bar along the bottom of the form's client area, across it
fn expectAlongBottom(made: *const Made) !void {
    var client: win32.RECT = undefined;
    _ = win32.GetClientRect(made.form.hwnd, &client);
    const at = made.place(.status);
    try testing.expectEqual(client.bottom, at.bottom);
    try testing.expectEqual(client.left, at.left);
    try testing.expectEqual(client.right, at.right);
}

test "a status bar keeps along the bottom as the form is sized" {
    var made: Made = undefined;
    try made.make(&desc);
    try expectAlongBottom(&made);
    _ = win32.SetWindowPos(made.form.hwnd, null, -30000, -30000, 700, 500, .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    try expectAlongBottom(&made);
    _ = try made.done();
}

/// A form whose controls follow its edges: kept, anchored, docked, and a status bar
const layout_desc: riptide_form.Form = .{
    .title = "layout",
    .width = 300,
    .height = 200,
    .controls = &.{
        .{ .kind = .label, .text = "kept", .x = 120, .y = 10, .width = 60, .height = 20 },
        .{ .kind = .button, .text = "OK", .x = 210, .y = 140, .width = 80, .height = 26, .anchor = .{ .right = true, .bottom = true } },
        .{ .kind = .textbox, .x = 120, .y = 40, .width = 170, .height = 23, .anchor = .{ .left = true, .right = true } },
        .{ .kind = .label, .text = "middle", .x = 120, .y = 80, .width = 60, .height = 20, .anchor = .{ .none = true } },
        .{ .kind = .listbox, .x = 0, .y = 0, .width = 100, .height = 100, .dock = .left },
        .{ .kind = .statusbar, .text = "Ready", .x = 0, .y = 178, .width = 300, .height = 22 },
    },
};

/// The rectangle of the control at `i` in the form's client area
fn placeAt(made: *const Made, i: usize) win32.RECT {
    var rect: win32.RECT = undefined;
    _ = win32.GetWindowRect(made.controls[i], &rect);
    _ = win32.MapWindowPoints(null, made.form.hwnd, @ptrCast(&rect), 2);
    return rect;
}

test "anchored and docked controls follow the form's size" {
    var made: Made = undefined;
    try made.make(&layout_desc);
    const dpi = win32.GetDpiForWindow(made.form.hwnd);
    const s = struct {
        fn rect(d: u32, x: i32, y: i32, w: i32, h: i32) win32.RECT {
            return .{ .left = scaled(x, d), .top = scaled(y, d), .right = scaled(x, d) + scaled(w, d), .bottom = scaled(y, d) + scaled(h, d) };
        }
    };
    // as designed, but the docked list, which takes the left edge above the status bar
    try testing.expectEqual(s.rect(dpi, 210, 140, 80, 26), placeAt(&made, 1));
    var bar: win32.RECT = undefined;
    _ = win32.GetWindowRect(made.controls[5], &bar);
    const bar_height = bar.bottom - bar.top;
    try testing.expectEqual(win32.RECT{ .left = 0, .top = 0, .right = scaled(100, dpi), .bottom = scaled(200, dpi) - bar_height }, placeAt(&made, 4));
    // 100 pixels wider and 60 taller
    var rect: win32.RECT = .{ .left = 0, .top = 0, .right = scaled(300, dpi) + 100, .bottom = scaled(200, dpi) + 60 };
    _ = win32.AdjustWindowRectExForDpi(&rect, win32.WS_OVERLAPPEDWINDOW, 0, win32.WS_EX_CONTROLPARENT, dpi);
    _ = win32.SetWindowPos(made.form.hwnd, null, -30000, -30000, rect.right - rect.left, rect.bottom - rect.top, .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    try testing.expectEqual(s.rect(dpi, 120, 10, 60, 20), placeAt(&made, 0));
    var ok = s.rect(dpi, 210, 140, 80, 26);
    _ = win32.OffsetRect(&ok, 100, 60);
    try testing.expectEqual(ok, placeAt(&made, 1));
    var name = s.rect(dpi, 120, 40, 170, 23);
    name.right += 100;
    try testing.expectEqual(name, placeAt(&made, 2));
    var middle = s.rect(dpi, 120, 80, 60, 20);
    _ = win32.OffsetRect(&middle, 50, 30);
    try testing.expectEqual(middle, placeAt(&made, 3));
    try testing.expectEqual(win32.RECT{ .left = 0, .top = 0, .right = scaled(100, dpi), .bottom = scaled(200, dpi) + 60 - bar_height }, placeAt(&made, 4));
    _ = try made.done();
}

test "the window is kept no smaller than the form's minimum" {
    var made: Made = undefined;
    try made.make(&desc);
    const dpi = win32.GetDpiForWindow(made.form.hwnd);
    var limits = std.mem.zeroes(win32.MINMAXINFO);
    _ = made.send(win32.WM_GETMINMAXINFO, 0, @bitCast(@intFromPtr(&limits)));
    var rect: win32.RECT = .{ .left = 0, .top = 0, .right = scaled(desc.min_width, dpi), .bottom = scaled(desc.min_height, dpi) };
    _ = win32.AdjustWindowRectExForDpi(&rect, win32.WS_OVERLAPPEDWINDOW, 1, win32.WS_EX_CONTROLPARENT, dpi);
    try testing.expectEqual(rect.right - rect.left, limits.ptMinTrackSize.x);
    try testing.expectEqual(rect.bottom - rect.top, limits.ptMinTrackSize.y);
    _ = try made.done();

    // a form without one leaves the limits alone
    var free = desc;
    free.min_width = 0;
    free.min_height = 0;
    try made.make(&free);
    limits = std.mem.zeroes(win32.MINMAXINFO);
    limits.ptMinTrackSize = .{ .x = 7, .y = 9 };
    _ = made.send(win32.WM_GETMINMAXINFO, 0, @bitCast(@intFromPtr(&limits)));
    try testing.expectEqual(win32.POINT{ .x = 7, .y = 9 }, limits.ptMinTrackSize);
    _ = try made.done();
}

/// Expects the item at `place` of `menu` to have the text `want`, with its `&`
fn expectLabel(menu: ?win32.HMENU, place: u32, want: []const u8) !void {
    var buf: [64]u16 = undefined;
    const len = win32.GetMenuStringW(menu, place, @ptrCast(&buf), buf.len, win32.MF_BYPOSITION);
    var utf8: [128]u8 = undefined;
    const n = try std.unicode.utf16LeToUtf8(&utf8, buf[0..@intCast(len)]);
    try testing.expectEqualStrings(want, utf8[0..n]);
}

test "the menu is made from the description, and its items call their handlers" {
    var made: Made = undefined;
    try made.make(&desc);
    const bar = win32.GetMenu(made.form.hwnd);
    try testing.expect(bar != null);
    try testing.expectEqual(2, win32.GetMenuItemCount(bar));
    try expectLabel(bar, 0, "&File");
    try expectLabel(bar, 1, "&Help");
    const file = win32.GetSubMenu(bar, 0);
    try testing.expectEqual(3, win32.GetMenuItemCount(file));
    // a word that begins with the letter takes the mark, `&` is doubled, and the shortcut follows a tab
    try expectLabel(file, 0, "Open && &save\tCtrl+S");
    try expectLabel(win32.GetSubMenu(file, 2), 0, "&Deeper\tShift+Alt+F5");
    // the IDs count the items depth first from 0x4000; a menu's command has no lparam
    for ([_]usize{ 1, 4, 5 }, 1..) |index, calls| {
        _ = made.send(win32.WM_COMMAND, 0x4000 + index, 0);
        try testing.expectEqual(calls, made.log.menu);
    }
    // the separator and the items that open a submenu do nothing
    for ([_]usize{ 0, 2, 3, 6 }) |index| _ = made.send(win32.WM_COMMAND, 0x4000 + index, 0);
    try testing.expectEqual(3, made.log.menu);
    // the client area is the form's size, below the menu bar
    const dpi = win32.GetDpiForWindow(made.form.hwnd);
    var client: win32.RECT = undefined;
    _ = win32.GetClientRect(made.form.hwnd, &client);
    try testing.expectEqual(scaled(desc.width, dpi), client.right);
    try testing.expectEqual(scaled(desc.height, dpi), client.bottom);
    _ = try made.done();
}

fn flagBits(flags: win32.ACCEL_VIRT_FLAGS) u8 {
    return @bitCast(flags);
}

test "the menu's shortcuts are an accelerator table, whose commands call the items' handlers" {
    var made: Made = undefined;
    try made.make(&desc);
    var table: [4]win32.ACCEL = undefined;
    try testing.expectEqual(2, win32.CopyAcceleratorTableW(made.form.accel, &table, table.len));
    try testing.expectEqual(flagBits(win32.FVIRTKEY) | flagBits(win32.FCONTROL), flagBits(table[0].fVirt));
    try testing.expectEqual(.{ 'S', 0x4001 }, .{ table[0].key, table[0].cmd });
    try testing.expectEqual(flagBits(win32.FVIRTKEY) | flagBits(win32.FSHIFT) | flagBits(win32.FALT), flagBits(table[1].fVirt));
    try testing.expectEqual(.{ @backingInt(win32.VK_F5), 0x4004 }, .{ table[1].key, table[1].cmd });
    // an accelerator's command has the code 1
    _ = made.send(win32.WM_COMMAND, (1 << 16) | 0x4004, 0);
    try testing.expectEqual(1, made.log.menu);
    _ = try made.done();
    try testing.expectEqual(null, made.form.accel);
}

test "Tab goes by the tab order, past what takes no focus" {
    var made: Made = undefined;
    try made.make(&desc);
    const f = &made.form;
    // the cancel button is disabled, the label hidden and no tab stop
    try testing.expectEqual(made.window(.slider), f.nextTabStop(null, false));
    try testing.expectEqual(made.window(.ok), f.nextTabStop(made.window(.slider), false));
    try testing.expectEqual(made.window(.name), f.nextTabStop(made.window(.ok), false));
    try testing.expectEqual(made.window(.date), f.nextTabStop(made.window(.name), false));
    try testing.expectEqual(made.window(.list), f.nextTabStop(made.window(.date), false));
    try testing.expectEqual(made.window(.slider), f.nextTabStop(made.window(.list), false));
    try testing.expectEqual(made.window(.list), f.nextTabStop(made.window(.slider), true));
    try testing.expectEqual(made.window(.name), f.nextTabStop(made.window(.date), true));
    try testing.expectEqual(made.window(.list), f.nextTabStop(null, true));
    // from a control that takes no focus, the next after it
    try testing.expectEqual(made.window(.date), f.nextTabStop(made.window(.cancel), false));
    _ = try made.done();
}

// overlapping controls with no tab order: radio buttons, a text box, and
// controls that take no focus
const rows_desc: riptide_form.Form = .{
    .title = "rows",
    .width = 300,
    .height = 200,
    .controls = &.{
        .{ .kind = .groupbox, .text = "group", .x = 8, .y = 8, .width = 200, .height = 120 },
        .{ .kind = .radio, .text = "one", .x = 20, .y = 30, .width = 100, .height = 20 },
        .{ .kind = .radio, .text = "two", .x = 20, .y = 55, .width = 100, .height = 20, .disabled = true },
        .{ .kind = .radio, .text = "three", .x = 20, .y = 80, .width = 100, .height = 20 },
        .{ .kind = .label, .text = "note", .x = 20, .y = 140, .width = 80, .height = 20, .hidden = true },
        .{ .kind = .textbox, .x = 20, .y = 160, .width = 120, .height = 23 },
    },
};

test "the last row is on top, and every control clips its siblings" {
    var made: Made = undefined;
    try made.make(&rows_desc);
    try testing.expectEqual(made.controls[5], win32.GetWindow(made.form.hwnd, win32.GW_CHILD));
    for (1..rows_desc.controls.len) |i| try testing.expectEqual(made.controls[i - 1], win32.GetWindow(made.controls[i], win32.GW_HWNDNEXT));
    for (made.controls[0..rows_desc.controls.len]) |c| {
        const style: u32 = @bitCast(win32.GetWindowLongW(c, win32.GWL_STYLE));
        try testing.expect(style & @as(u32, @bitCast(win32.WS_CLIPSIBLINGS)) != 0);
    }
    _ = try made.done();
}

test "Tab and the arrows go by the rows' order without a tab order" {
    var made: Made = undefined;
    try made.make(&rows_desc);
    const f = &made.form;
    const c = made.controls;
    // the group box and the label are no tab stops, the second radio button disabled
    try testing.expectEqual(c[1], f.nextTabStop(null, false));
    // Tab stops at the first of a group's radio buttons while none is checked
    try testing.expectEqual(c[5], f.nextTabStop(c[1], false));
    try testing.expectEqual(c[5], f.nextTabStop(c[3], false));
    try testing.expectEqual(c[1], f.nextTabStop(c[5], false));
    try testing.expectEqual(c[1], f.nextTabStop(c[5], true));
    try testing.expectEqual(c[5], f.nextTabStop(null, true));
    // at the checked one, both ways
    _ = win32.SendMessageW(c[3], win32.BM_CLICK, 0, 0);
    try testing.expectEqual(c[3], f.nextTabStop(null, false));
    try testing.expectEqual(c[5], f.nextTabStop(c[3], false));
    try testing.expectEqual(c[3], f.nextTabStop(c[5], true));
    // at the first when the one checked is disabled
    _ = win32.SendMessageW(c[3], win32.BM_SETCHECK, @backingInt(win32.BST_UNCHECKED), 0);
    _ = win32.SendMessageW(c[2], win32.BM_SETCHECK, @backingInt(win32.BST_CHECKED), 0);
    try testing.expectEqual(c[1], f.nextTabStop(null, false));
    try testing.expectEqual(c[5], f.nextTabStop(c[1], false));
    // the arrows go round the group box, past the disabled one, and round the
    // rest of the form, where the group box itself takes no focus
    try testing.expectEqual(c[3], f.nextGroupItem(c[1], false));
    try testing.expectEqual(c[1], f.nextGroupItem(c[3], false));
    try testing.expectEqual(c[1], f.nextGroupItem(c[3], true));
    try testing.expectEqual(c[5], f.nextGroupItem(c[5], false));
    try testing.expectEqual(c[5], f.nextGroupItem(null, false));
    try testing.expectEqual(c[5], f.nextGroupItem(null, true));
    _ = try made.done();
}

const RadioControl = enum { free_1, outer, outer_1, inner, inner_1, tabs, page_1, paged, paged_1, around_tabs, free_2, outer_2, inner_2, page_2 };
const radio_tabs = @backingInt(RadioControl.tabs);

// radio buttons in a group box, in one within it, on a page, in a group box
// on the page, and in none, their rows mixed
const radio_desc: riptide_form.Form = .{
    .title = "radios",
    .width = 400,
    .height = 240,
    .controls = &.{
        .{ .kind = .radio, .x = 8, .y = 170, .width = 80, .height = 20, .click = clicked },
        .{ .kind = .groupbox, .x = 8, .y = 8, .width = 180, .height = 150 },
        .{ .kind = .radio, .x = 20, .y = 30, .width = 80, .height = 20 },
        .{ .kind = .groupbox, .x = 16, .y = 80, .width = 150, .height = 70 },
        .{ .kind = .radio, .x = 24, .y = 100, .width = 80, .height = 20 },
        .{ .kind = .tabs, .x = 200, .y = 8, .width = 180, .height = 180, .pages = &.{"One"} },
        .{ .kind = .radio, .x = 210, .y = 40, .width = 80, .height = 20, .tab = radio_tabs, .page = 1 },
        .{ .kind = .groupbox, .x = 206, .y = 90, .width = 160, .height = 80, .tab = radio_tabs, .page = 1 },
        .{ .kind = .radio, .x = 214, .y = 110, .width = 80, .height = 20, .tab = radio_tabs, .page = 1 },
        .{ .kind = .groupbox, .x = 196, .y = 4, .width = 190, .height = 190 },
        .{ .kind = .radio, .x = 8, .y = 195, .width = 80, .height = 20 },
        // past its box's edge, its corner in it
        .{ .kind = .radio, .x = 20, .y = 55, .width = 300, .height = 20 },
        .{ .kind = .radio, .x = 24, .y = 122, .width = 80, .height = 20, .disabled = true },
        .{ .kind = .radio, .x = 210, .y = 62, .width = 80, .height = 20, .tab = radio_tabs, .page = 1 },
    },
};

test "a click checks a radio button and unchecks the others in its group box or on its page" {
    var made: Made = undefined;
    try made.make(&radio_desc);
    const f = &made.form;
    const Click = struct { which: RadioControl, checked: []const RadioControl };
    for ([_]Click{
        .{ .which = .free_1, .checked = &.{.free_1} },
        .{ .which = .outer_1, .checked = &.{ .free_1, .outer_1 } },
        .{ .which = .inner_2, .checked = &.{ .free_1, .outer_1, .inner_2 } },
        .{ .which = .page_1, .checked = &.{ .free_1, .outer_1, .inner_2, .page_1 } },
        .{ .which = .paged_1, .checked = &.{ .free_1, .outer_1, .inner_2, .page_1, .paged_1 } },
        .{ .which = .free_2, .checked = &.{ .free_2, .outer_1, .inner_2, .page_1, .paged_1 } },
        .{ .which = .outer_2, .checked = &.{ .free_2, .outer_2, .inner_2, .page_1, .paged_1 } },
        // a disabled one is unchecked too
        .{ .which = .inner_1, .checked = &.{ .free_2, .outer_2, .inner_1, .page_1, .paged_1 } },
        .{ .which = .page_2, .checked = &.{ .free_2, .outer_2, .inner_1, .page_2, .paged_1 } },
        .{ .which = .page_2, .checked = &.{ .free_2, .outer_2, .inner_1, .page_2, .paged_1 } },
    }) |click| {
        const window = f.control(click.which);
        _ = made.send(win32.WM_COMMAND, @intCast(win32.GetDlgCtrlID(window)), @bitCast(@intFromPtr(window)));
        for (std.enums.values(RadioControl)) |which| {
            const checked = win32.SendMessageW(f.control(which), win32.BM_GETCHECK, 0, 0) == @backingInt(win32.BST_CHECKED);
            try testing.expectEqual(std.mem.findScalar(RadioControl, click.checked, which) != null, checked);
        }
    }
    try testing.expectEqual(1, made.log.click);
    // the arrows go by the same groups, and never to a tab control
    const Arrow = struct { from: RadioControl, back: bool, to: RadioControl };
    for ([_]Arrow{
        .{ .from = .free_1, .back = false, .to = .free_2 },
        .{ .from = .free_2, .back = false, .to = .free_1 },
        .{ .from = .outer_1, .back = false, .to = .outer_2 },
        .{ .from = .outer_1, .back = true, .to = .outer_2 },
        .{ .from = .inner_1, .back = false, .to = .inner_1 },
        .{ .from = .page_1, .back = false, .to = .page_2 },
        .{ .from = .paged_1, .back = true, .to = .paged_1 },
    }) |a| try testing.expectEqual(f.control(a.to), f.nextGroupItem(f.control(a.from), a.back));
    try testing.expectEqual(null, f.nextGroupItem(f.control(RadioControl.tabs), false));
    _ = try made.done();
}

const past_tabs_desc: riptide_form.Form = .{
    .title = "past tabs",
    .width = 400,
    .height = 200,
    .controls = &.{
        .{ .kind = .radio, .x = 8, .y = 8, .width = 80, .height = 20 },
        .{ .kind = .tabs, .x = 100, .y = 8, .width = 120, .height = 80, .pages = &.{"One"} },
        .{ .kind = .textbox, .x = 240, .y = 8, .width = 80, .height = 23 },
        .{ .kind = .button, .x = 240, .y = 40, .width = 80, .height = 26 },
    },
};

test "the arrows pass by a tab control, which would keep the focus, and go to the other controls" {
    var made: Made = undefined;
    try made.make(&past_tabs_desc);
    const f = &made.form;
    const c = made.controls;
    try testing.expectEqual(c[2], f.nextGroupItem(c[0], false));
    try testing.expectEqual(c[0], f.nextGroupItem(c[2], true));
    try testing.expectEqual(c[3], f.nextGroupItem(c[0], true));
    // Tab goes there still
    try testing.expectEqual(c[1], f.nextTabStop(c[0], false));
    _ = try made.done();
}

const keys_desc: riptide_form.Form = .{
    .title = "keys",
    .width = 200,
    .height = 100,
    .closing = mayClose,
    .controls = &.{.{ .kind = .textbox, .x = 10, .y = 10, .width = 120, .height = 23, .key_down = pressed, .character = typed }},
};

/// The text of a control, as UTF-8 in `buffer`
fn textOf(hwnd: win32.HWND, buffer: []u8) ![]const u8 {
    var wide: [64]u16 = undefined;
    const len: usize = @intCast(win32.GetWindowTextW(hwnd, @ptrCast(&wide), wide.len));
    const n = try std.unicode.utf16LeToUtf8(buffer, wide[0..len]);
    return buffer[0..n];
}

const letters_desc: riptide_form.Form = .{
    .title = "letters",
    .width = 220,
    .height = 110,
    .controls = &.{
        .{ .kind = .label, .text = "&Name:", .x = 10, .y = 10, .width = 60, .height = 20 },
        .{ .kind = .textbox, .x = 80, .y = 10, .width = 120, .height = 23 },
        .{ .kind = .label, .text = "A && B, &Code", .x = 10, .y = 40, .width = 60, .height = 20 },
        .{ .kind = .textbox, .x = 80, .y = 40, .width = 120, .height = 23 },
        .{ .kind = .label, .text = "&Hidden", .x = 10, .y = 70, .width = 60, .height = 20, .hidden = true },
        .{ .kind = .button, .text = "OK", .x = 80, .y = 70, .width = 80, .height = 26 },
    },
};

test "a label's & letter takes the focus to the next tab stop after it by the rows' order" {
    var made: Made = undefined;
    try made.make(&letters_desc);
    const f = &made.form;
    try testing.expectEqual(made.controls[1], f.mnemonic('n'));
    try testing.expectEqual(made.controls[1], f.mnemonic('N'));
    try testing.expectEqual(made.controls[3], f.mnemonic('c'));
    // && is an ampersand; a hidden label has no letter
    try testing.expectEqual(null, f.mnemonic('b'));
    try testing.expectEqual(null, f.mnemonic('h'));
    try testing.expectEqual(null, f.mnemonic('x'));
    _ = try made.done();
}

test "a text box's keys and characters go to their handlers first, which may take them" {
    var made: Made = undefined;
    try made.make(&keys_desc);
    const box = made.form.controls[0] orelse return error.TestControlNotMade;
    _ = win32.SetWindowTextW(box, std.unicode.utf8ToUtf16LeStringLiteral("ab"));
    _ = win32.SendMessageW(box, win32.EM_SETSEL, 0, 0);
    // the first Delete is taken, the second deletes; the x is taken, the c typed
    const delete: usize = @backingInt(win32.VK_DELETE);
    for ([_]u32{ win32.WM_KEYDOWN, win32.WM_KEYDOWN, win32.WM_CHAR, win32.WM_CHAR }, [_]usize{ delete, delete, 'x', 'c' }) |message, wparam| {
        _ = win32.PostMessageW(box, message, wparam, 0);
    }
    win32.PostQuitMessage(0);
    _ = made.form.run();
    try testing.expectEqual(2, made.log.keys);
    try testing.expectEqual(2, made.log.characters);
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("cb", try textOf(box, &buffer));
    _ = try made.done();
}

test "the closing handler may keep the form open" {
    var made: Made = undefined;
    try made.make(&keys_desc);
    _ = made.send(win32.WM_CLOSE, 0, 0);
    try testing.expectEqual(1, made.log.asked_close);
    try testing.expect(made.form.hwnd != null);
    _ = made.send(win32.WM_CLOSE, 0, 0);
    try testing.expectEqual(2, made.log.asked_close);
    try testing.expectEqual(null, made.form.hwnd);
    try testing.expect(try made.done());
}

const TabsControl = enum { tabs, first, second };

const tabs_desc: riptide_form.Form = .{
    .title = "tabs",
    .width = 300,
    .height = 200,
    .controls = &.{
        .{ .kind = .tabs, .x = 8, .y = 8, .width = 280, .height = 180, .pages = &.{ "One", "Two" }, .select = selected },
        .{ .kind = .label, .text = "first", .x = 20, .y = 40, .width = 80, .height = 20, .tab = @backingInt(TabsControl.tabs), .page = 1 },
        .{ .kind = .button, .text = "second", .x = 20, .y = 40, .width = 80, .height = 26, .tab = @backingInt(TabsControl.tabs), .page = 2 },
    },
};

fn visible(window: ?win32.HWND) bool {
    const style: u32 = @bitCast(win32.GetWindowLongW(window, win32.GWL_STYLE));
    return style & @as(u32, @bitCast(win32.WS_VISIBLE)) != 0;
}

test "a tab control shows the controls of the page chosen, and is under them" {
    var made: Made = undefined;
    try made.make(&tabs_desc);
    const tab, const first, const second = .{ made.controls[0], made.controls[1], made.controls[2] };
    try testing.expectEqual(2, win32.SendMessageW(tab, win32.TCM_GETITEMCOUNT, 0, 0));
    try testing.expect(visible(first) and !visible(second));
    // the last row on top, the tab control under the controls on its pages
    try testing.expectEqual(first, win32.GetWindow(second, win32.GW_HWNDNEXT));
    try testing.expectEqual(tab, win32.GetWindow(first, win32.GW_HWNDNEXT));
    // the user chooses the second tab
    _ = win32.SendMessageW(tab, win32.TCM_SETCURSEL, 1, 0);
    var header: win32.NMHDR = .{ .hwndFrom = tab, .idFrom = @intCast(win32.GetDlgCtrlID(tab)), .code = rstd.windows.commctrl.TCN_SELCHANGE };
    _ = made.send(win32.WM_NOTIFY, header.idFrom, @bitCast(@intFromPtr(&header)));
    try testing.expect(!visible(first) and visible(second));
    try testing.expectEqual(1, made.log.select);
    _ = try made.done();
}

const GroupedControl = enum { free, tabs, paged, around_paged, around_free, last };

// group boxes whose rows come after the controls they are drawn around
const grouped_desc: riptide_form.Form = .{
    .title = "grouped",
    .width = 400,
    .height = 200,
    .controls = &.{
        .{ .kind = .radio, .text = "free", .x = 20, .y = 30, .width = 80, .height = 20 },
        .{ .kind = .tabs, .x = 140, .y = 8, .width = 240, .height = 180, .pages = &.{"One"} },
        .{ .kind = .button, .text = "paged", .x = 170, .y = 60, .width = 80, .height = 26, .tab = @backingInt(GroupedControl.tabs), .page = 1 },
        .{ .kind = .groupbox, .text = "around paged", .x = 160, .y = 40, .width = 200, .height = 120, .tab = @backingInt(GroupedControl.tabs), .page = 1 },
        .{ .kind = .groupbox, .text = "around free", .x = 8, .y = 8, .width = 120, .height = 60 },
        .{ .kind = .groupbox, .text = "last", .x = 8, .y = 80, .width = 120, .height = 60 },
    },
};

test "the group boxes are under every other control, those on a page over its tab control" {
    var made: Made = undefined;
    try made.make(&grouped_desc);
    var w = win32.GetWindow(made.form.hwnd, win32.GW_CHILD);
    for ([_]GroupedControl{ .paged, .free, .around_paged, .tabs, .last, .around_free }) |which| {
        try testing.expectEqual(made.form.control(which), w);
        w = win32.GetWindow(w, win32.GW_HWNDNEXT);
    }
    _ = try made.done();
}

const NestedControl = enum { inner, deep, outer, top };

// a tab control on the second page of another, before it in the table
const nested_desc: riptide_form.Form = .{
    .title = "nested",
    .width = 300,
    .height = 200,
    .controls = &.{
        .{ .kind = .tabs, .x = 16, .y = 40, .width = 260, .height = 140, .pages = &.{ "A", "B" }, .tab = @backingInt(NestedControl.outer), .page = 2 },
        .{ .kind = .label, .text = "deep", .x = 30, .y = 70, .width = 80, .height = 20, .tab = @backingInt(NestedControl.inner), .page = 1 },
        .{ .kind = .tabs, .x = 8, .y = 8, .width = 280, .height = 180, .pages = &.{ "One", "Two" } },
        .{ .kind = .button, .text = "top", .x = 20, .y = 40, .width = 80, .height = 26, .tab = @backingInt(NestedControl.outer), .page = 1 },
    },
};

// whether `a` is above `b` among their siblings
fn above(a: ?win32.HWND, b: ?win32.HWND) bool {
    var w = win32.GetWindow(a, win32.GW_HWNDNEXT);
    while (w) |next| : (w = win32.GetWindow(next, win32.GW_HWNDNEXT)) if (next == b) return true;
    return false;
}

// the user chooses `page` of the tab control `tab`, counted from 0
fn choose(made: *Made, tab: ?win32.HWND, page: usize) void {
    _ = win32.SendMessageW(tab, win32.TCM_SETCURSEL, page, 0);
    var header: win32.NMHDR = .{ .hwndFrom = tab, .idFrom = @intCast(win32.GetDlgCtrlID(tab)), .code = rstd.windows.commctrl.TCN_SELCHANGE };
    _ = made.send(win32.WM_NOTIFY, header.idFrom, @bitCast(@intFromPtr(&header)));
}

test "a tab control on a page of another shows its pages only with that page" {
    var made: Made = undefined;
    try made.make(&nested_desc);
    const inner, const deep, const outer, const top = .{ made.controls[0], made.controls[1], made.controls[2], made.controls[3] };
    try testing.expect(above(inner, outer) and above(deep, outer) and above(top, outer) and above(deep, inner));
    try testing.expect(visible(top) and !visible(inner) and !visible(deep));
    choose(&made, outer, 1);
    try testing.expect(!visible(top) and visible(inner) and visible(deep));
    choose(&made, inner, 1);
    try testing.expect(visible(inner) and !visible(deep));
    choose(&made, inner, 0);
    choose(&made, outer, 0);
    try testing.expect(visible(top) and !visible(inner) and !visible(deep));
    _ = try made.done();
}

const range_desc: riptide_form.Form = .{
    .title = "ranges",
    .width = 200,
    .height = 100,
    .controls = &.{
        .{ .kind = .progressbar, .x = 10, .y = 10, .width = 160, .height = 20, .value = 40 },
        .{ .kind = .slider, .x = 10, .y = 40, .width = 160, .height = 30, .minimum = -10, .maximum = 50, .value = 20 },
    },
};

test "a progress bar and a slider take their rows' ranges and values" {
    var made: Made = undefined;
    try made.make(&range_desc);
    const bar, const slider = .{ made.controls[0], made.controls[1] };
    try testing.expectEqual(0, win32.SendMessageW(bar, win32.PBM_GETRANGE, 1, 0));
    try testing.expectEqual(100, win32.SendMessageW(bar, win32.PBM_GETRANGE, 0, 0));
    try testing.expectEqual(40, win32.SendMessageW(bar, win32.PBM_GETPOS, 0, 0));
    try testing.expectEqual(-10, win32.SendMessageW(slider, win32.TBM_GETRANGEMIN, 0, 0));
    try testing.expectEqual(50, win32.SendMessageW(slider, win32.TBM_GETRANGEMAX, 0, 0));
    // TBM_GETPOS, which zigwin32 lacks
    try testing.expectEqual(20, win32.SendMessageW(slider, win32.WM_USER, 0, 0));
    _ = try made.done();
}

test "a text box's own text, as it is made, is no change" {
    var made: Made = undefined;
    try made.make(&.{ .title = "told", .width = 200, .height = 100, .controls = &.{
        .{ .kind = .textbox, .text = "text", .x = 10, .y = 10, .width = 160, .height = 23, .change = changed },
        .{ .kind = .button, .text = "after", .x = 10, .y = 40, .width = 80, .height = 26 },
    } });
    try testing.expectEqual(0, made.log.change);
    _ = win32.SetWindowTextW(made.controls[0], win32.L("other"));
    try testing.expectEqual(1, made.log.change);
    _ = try made.done();
}

test "closing the form lets go of its window and font" {
    var made: Made = undefined;
    try made.make(&desc);
    try testing.expect(made.form.font != null);
    const hwnd = made.form.hwnd orelse return error.TestNoWindow;
    _ = win32.DestroyWindow(hwnd);
    try testing.expectEqual(null, made.form.hwnd);
    try testing.expectEqual(null, made.form.font);
    try testing.expect(try made.done());
}

test "a form owned by another is above it, and closing it does not end the loop" {
    var main: Made = undefined;
    try main.make(&desc);
    var second: Made = undefined;
    second = .{ .form = .{ .desc = &desc, .controls = undefined, .owner = &main.form } };
    second.form.controls = &second.controls;
    second.form.user = &second.log;
    try second.form.create(win32.GetModuleHandleW(null), win32.SW_HIDE);
    try testing.expectEqual(main.form.hwnd, win32.GetWindow(second.form.hwnd, win32.GW_OWNER));
    try testing.expect(!try second.done());
    try testing.expect(try main.done());
}

test "a modal form disables its owner until it closes, and gives its result" {
    var main: Made = undefined;
    try main.make(&desc);
    var controls: [1]?win32.HWND = @splat(null);
    var dialog: Instance = .{ .desc = &dialog_desc, .controls = &controls };
    var asked: Asked = .{};
    try testing.expectEqual(7, try showDialog(&main.form, &asked, &dialog));
    try testing.expect(asked.owner_disabled);
    try testing.expectEqual(null, dialog.hwnd);
    try testing.expect(win32.IsWindowEnabled(main.form.hwnd) != 0);
    // Escape closes it with 0
    asked = .{ .escape = true };
    try testing.expectEqual(0, try showDialog(&main.form, &asked, &dialog));
    try testing.expectEqual(null, dialog.hwnd);
    // the owner stays open
    try testing.expect(!drain());
    try testing.expect(try main.done());
}

test "a quit while a modal form is shown ends its loop and is posted again" {
    var main: Made = undefined;
    try main.make(&desc);
    var controls: [1]?win32.HWND = @splat(null);
    var dialog: Instance = .{ .desc = &dialog_desc, .controls = &controls };
    var asked: Asked = .{ .quit = true };
    try testing.expectEqual(0, try showDialog(&main.form, &asked, &dialog));
    try testing.expect(win32.IsWindowEnabled(main.form.hwnd) != 0);
    var msg: win32.MSG = undefined;
    try testing.expect(win32.PeekMessageW(&msg, null, win32.WM_QUIT, win32.WM_QUIT, win32.PM_REMOVE) != 0);
    try testing.expectEqual(5, msg.wParam);
    if (dialog.hwnd) |hwnd| _ = win32.DestroyWindow(hwnd);
    try testing.expect(try main.done());
}
