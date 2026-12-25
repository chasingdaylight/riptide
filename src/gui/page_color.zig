//! What a control on a page of a tab control is drawn on: the color the tab
//! control paints its pages in, not the form's gray. The design surface and
//! the preview answer the control's WM_CTLCOLORSTATIC and WM_CTLCOLORBTN with
//! it, and paint it beside the tabs of a tab control on a page, which asks
//! for that with WM_ERASEBKGND and WM_PRINTCLIENT; as the standard files do.

const kinds = @import("../form/kinds.zig");
const win32 = @import("rstd").win32.everything;

/// Whether a control of `kind` shows what is behind it, if only at its
/// corners, rather than a background of its own
pub fn shows(kind: kinds.Kind) bool {
    return switch (kind) {
        .label, .button, .checkbox, .radio, .groupbox, .slider, .picture, .tabs => true,
        .textbox, .listbox, .combobox, .progressbar, .datepicker, .listview, .treeview, .statusbar => false,
    };
}

/// The answer to those messages, whose device context is `dc`, from a
/// control on a page of the tab control `tabs`: a brush of its pages' color
pub fn brush(dc: ?win32.HDC, tabs: win32.HWND) win32.LRESULT {
    const color = pageColor(dc, tabs);
    _ = win32.SetBkColor(dc, color);
    _ = win32.SetDCBrushColor(dc, color);
    return @bitCast(@intFromPtr(win32.GetStockObject(win32.DC_BRUSH)));
}

/// The control whose background the form `form` is asked to paint in `dc` by
/// WM_ERASEBKGND or WM_PRINTCLIENT; null when it is the form's own
pub fn asking(form: win32.HWND, dc: ?win32.HDC) ?win32.HWND {
    const from = win32.WindowFromDC(dc) orelse return null;
    return if (from == form) null else from;
}

/// Fills what `dc` shows with the color of the pages of the tab control `tabs`
pub fn paint(dc: ?win32.HDC, tabs: win32.HWND) void {
    var area: win32.RECT = undefined;
    _ = win32.GetClipBox(dc, &area);
    _ = win32.FillRect(dc, &area, @ptrFromInt(@as(usize, @bitCast(brush(dc, tabs)))));
}

/// Fills the group box `window`, which draws its frame alone, with what its
/// parent says is behind it
pub fn fill(window: ?win32.HWND, dc: win32.WPARAM) void {
    var area: win32.RECT = undefined;
    _ = win32.GetClientRect(window, &area);
    const behind = win32.SendMessageW(win32.GetParent(window), win32.WM_CTLCOLORSTATIC, dc, @bitCast(@intFromPtr(window)));
    _ = win32.FillRect(@ptrFromInt(dc), &area, @ptrFromInt(@as(usize, @bitCast(behind))));
}

/// A subclass procedure for a group box on a page, which fills it
pub fn filled(window: ?win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, id: usize, data: usize) callconv(.winapi) win32.LRESULT {
    _ = .{ id, data };
    if (message != win32.WM_ERASEBKGND) return win32.DefSubclassProc(window, message, wparam, lparam);
    fill(window, wparam);
    return 1;
}

// what the tab control paints in the middle of its pages, in a device context like `dc`
fn pageColor(dc: ?win32.HDC, tabs: win32.HWND) win32.COLORREF {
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
    _ = win32.SetViewportOrgEx(memory, -@divTrunc(r.left + r.right, 2), -@divTrunc(r.top + r.bottom, 2), null);
    _ = win32.SendMessageW(tabs, win32.WM_PRINTCLIENT, @intFromPtr(memory), win32.PRF_CLIENT);
    _ = win32.SetViewportOrgEx(memory, 0, 0, null);
    const color = win32.GetPixel(memory, 0, 0);
    return if (color == win32.COLORREF.invalid) face else color;
}
