//! The preview of a form: a window of its own, owned by RIPTIDE's, holding
//! the form's menu and controls as the standard files make them, live but
//! with no handlers. It is shown without activating and never takes the
//! focus by itself; one is open at a time. `src/designer/preview.zig` says
//! what it holds.

const std = @import("std");
const rstd = @import("rstd");

const Form = @import("../form/Form.zig");
const Host = @import("Host.zig");
const controls = @import("controls.zig");
const images = @import("images.zig");
const layout = @import("../form/layout.zig");
const line = @import("table.zig");
const page_color = @import("page_color.zig");
const plans = @import("../designer/preview.zig");

const keys = Form.menus.keys;
const menus = rstd.windows.menu;
const win32 = rstd.win32.everything;

const Allocator = std.mem.Allocator;
const L = win32.L;

const class = L("RiptidePreview");
const style = win32.WS_OVERLAPPEDWINDOW;
const ex_style = win32.WS_EX_CONTROLPARENT;

/// The open preview
pub const Open = struct {
    gpa: Allocator,
    /// Where it is kept while it is open
    slot: *?*Open,
    arena: std.heap.ArenaAllocator,
    /// Its title, menu and pages' titles are the form's, read only in `show`
    plan: plans.Plan,
    hwnd: ?win32.HWND = null,
    /// One per child of the plan; null where Windows made none
    children: []?win32.HWND = &.{},
    /// Which children take the focus by Tab, as of the last Tab
    stops: []bool = &.{},
    /// Which are radio buttons that are checked, as of then
    checked: []bool = &.{},
    /// Where `WM_SIZE` puts the children (`Plan.layOut`)
    places: []?layout.Rect = &.{},
    font: ?win32.HFONT = null,
    /// The child that had the focus when the preview was deactivated
    focus: ?win32.HWND = null,
};

/// Shows `form`, whose file is `form_path`, in a new preview, owned by
/// `owner` and kept in `slot`, closing the one there
pub fn show(slot: *?*Open, gpa: Allocator, instance: ?win32.HINSTANCE, owner: win32.HWND, procedures: *const line.Procedures, form: *const Form, form_path: []const u8) Allocator.Error!void {
    if (slot.*) |p| close(p);
    const p = try gpa.create(Open);
    p.* = .{ .gpa = gpa, .slot = slot, .arena = .init(gpa), .plan = undefined };
    var made: ?win32.HWND = null;
    errdefer if (made) |hwnd| {
        // frees `p` as it goes
        _ = win32.DestroyWindow(hwnd);
    } else free(p);
    const a = p.arena.allocator();
    const dpi = win32.GetDpiForWindow(owner);
    p.plan = try plans.plan(a, form, dpi);
    p.children = try a.alloc(?win32.HWND, p.plan.children.len);
    @memset(p.children, null);
    p.stops = try a.alloc(bool, p.plan.children.len);
    p.checked = try a.alloc(bool, p.plan.children.len);
    p.places = try a.alloc(?layout.Rect, p.plan.children.len);
    const title = try Host.widen(a, p.plan.title);
    const classes = try a.alloc([:0]const u16, p.plan.children.len);
    const texts = try a.alloc([:0]const u16, p.plan.children.len);
    for (p.plan.children, 0..) |child, i| {
        classes[i] = try Host.widen(a, child.class);
        texts[i] = try Host.widen(a, child.text);
    }
    const bar = makeMenu(p.plan.menu);
    var rect: win32.RECT = .{ .left = 0, .top = 0, .right = p.plan.width, .bottom = p.plan.height };
    _ = win32.AdjustWindowRectExForDpi(&rect, style, @intFromBool(bar != null), ex_style, dpi);
    slot.* = p;
    made = win32.CreateWindowExW(ex_style, class, title, style, win32.CW_USEDEFAULT, win32.CW_USEDEFAULT, rect.right - rect.left, rect.bottom - rect.top, owner, bar, instance, p);
    const hwnd = made orelse {
        if (bar) |m| _ = win32.DestroyMenu(m);
        // a window that failed in its creation has been freed by `WM_NCDESTROY`
        if (slot.* == p) {
            slot.* = null;
            free(p);
        }
        return;
    };
    p.font = Host.makeFont(dpi);
    for (p.plan.children, p.children, classes, texts) |child, *window, class_name, text| {
        window.* = win32.CreateWindowExW(@bitCast(child.ex_style), class_name, text, @bitCast(child.style), child.x, child.y, child.width, child.height, hwnd, null, instance, null);
        const w = window.* orelse continue;
        _ = win32.SendMessageW(w, win32.WM_SETFONT, @intFromPtr(p.font), 1);
        if (child.kind == .groupbox and child.tab != null) _ = win32.SetWindowSubclass(w, procedures.controls.get(.page_box), 1, 0);
        controls.setRange(w, child.kind, child.range);
        if (child.kind.info().shows_image) images.set(w, child.kind, "", child.image, try images.load(gpa, form_path, child.image, child.kind, child.width, child.height, dpi));
    }
    // a tab control's tabs
    for (p.plan.children, p.children) |child, window| {
        for (child.pages, 0..) |page, k| {
            var item = std.mem.zeroes(win32.TCITEMW);
            item.mask = win32.TCIF_TEXT;
            item.pszText = (try Host.widen(a, page)).ptr;
            _ = win32.SendMessageW(window, win32.TCM_INSERTITEMW, k, @bitCast(@intFromPtr(&item)));
        }
    }
    // each tab control under the controls on its pages (null is HWND_TOP)
    var above: ?win32.HWND = null;
    for (p.plan.stacking) |i| {
        const window = p.children[i] orelse continue;
        _ = win32.SetWindowPos(window, above, 0, 0, 0, 0, .{ .NOMOVE = 1, .NOSIZE = 1, .NOACTIVATE = 1 });
        above = window;
    }
    // a status bar's height is its own; the docked controls take the rest
    layOut(p, hwnd);
    // not activated, so the focus stays where the user has it
    _ = win32.ShowWindow(hwnd, win32.SW_SHOWNOACTIVATE);
}

pub fn close(p: *Open) void {
    if (p.hwnd) |hwnd| _ = win32.DestroyWindow(hwnd);
}

/// Takes the keys of a dialog for the preview's controls as the standard
/// files do: Tab and a label's & letter by the form's tab order or its rows'
/// order, the arrows within a group by the rows' order, and the rest as the
/// dialog manager does. Returns whether it took the message.
pub fn dialogMessage(p: *Open, msg: *win32.MSG) bool {
    const hwnd = p.hwnd orelse return false;
    if (msg.hwnd != hwnd and win32.IsChild(hwnd, msg.hwnd) == 0) return false;
    if (msg.message == win32.WM_KEYDOWN and msg.wParam == @backingInt(win32.VK_TAB) and win32.GetKeyState(@backingInt(win32.VK_CONTROL)) >= 0) {
        tab(p, win32.GetKeyState(@backingInt(win32.VK_SHIFT)) < 0);
        return true;
    }
    if (arrow(p, msg)) return true;
    if (labelKey(p, msg)) return true;
    return win32.IsDialogMessageW(hwnd, msg) != 0;
}

// the place of the child with the focus, and in `p.stops` which children
// have the styles `also`, visible and enabled
fn survey(p: *const Open, also: u32) ?usize {
    var from: ?usize = null;
    const focus = win32.GetFocus();
    for (p.children, p.stops, 0..) |child, *stop, i| {
        stop.* = usable(child, also);
        const window = child orelse continue;
        if (focus != null and (window == focus or win32.IsChild(window, focus) != 0)) from = i;
    }
    return from;
}

fn usable(child: ?win32.HWND, also: u32) bool {
    const window = child orelse return false;
    const s: u32 = @bitCast(win32.GetWindowLongW(window, win32.GWL_STYLE));
    return s & also == also and s & bits(win32.WS_VISIBLE) != 0 and s & bits(win32.WS_DISABLED) == 0;
}

// the place of the child with the focus, and in `p.stops` where Tab stops
fn surveyStops(p: *const Open) ?usize {
    const from = survey(p, bits(win32.WS_TABSTOP));
    // Windows keeps the style only on the radio buttons that are checked
    for (p.plan.children, p.children, p.stops, p.checked) |child, window, *stop, *checked| {
        checked.* = child.kind == .radio and win32.SendMessageW(window, win32.BM_GETCHECK, 0, 0) == @backingInt(win32.BST_CHECKED);
        if (child.kind == .radio) stop.* = usable(window, 0);
    }
    plans.oneRadioStop(p.plan.children, p.plan.tab_order, p.checked, p.stops);
    return from;
}

// moves the focus on a Tab the user pressed, by the form's tab order
fn tab(p: *const Open, back: bool) void {
    const from = surveyStops(p);
    const next = plans.nextTabStop(p.plan.tab_order, p.stops, from, back) orelse return;
    showFocus(p);
    giveFocus(p, next);
}

// gives the focus to the child at `i`, a tab stop
fn giveFocus(p: *const Open, i: usize) void {
    const window = p.children[i] orelse return;
    setFocus(window);
    // as a dialog selects the text of the edit control it tabs to
    const code: usize = @bitCast(win32.SendMessageW(window, win32.WM_GETDLGCODE, 0, 0));
    if (code & win32.DLGC_HASSETSEL != 0) _ = win32.SendMessageW(window, win32.EM_SETSEL, 0, -1);
}

// gives the focus to `window`; a radio button that takes it would click itself
fn setFocus(window: win32.HWND) void {
    const code: usize = @bitCast(win32.SendMessageW(window, win32.WM_GETDLGCODE, 0, 0));
    const radio = code & win32.DLGC_RADIOBUTTON != 0;
    if (radio) _ = win32.SendMessageW(window, win32.BM_SETDONTCLICK, 1, 0);
    _ = win32.SetFocus(window);
    if (radio) _ = win32.SendMessageW(window, win32.BM_SETDONTCLICK, 0, 0);
}

// shows which control has the focus, once a key moves it
fn showFocus(p: *const Open) void {
    _ = win32.SendMessageW(p.hwnd, win32.WM_CHANGEUISTATE, (win32.UISF_HIDEFOCUS << 16) | win32.UIS_CLEAR, 0);
}

// on a label's & letter, typed with Alt or where the control with the focus
// takes no characters, moves the focus to the next tab stop after the label
fn labelKey(p: *const Open, msg: *const win32.MSG) bool {
    if (msg.message != win32.WM_SYSCHAR and msg.message != win32.WM_CHAR) return false;
    if (msg.message == win32.WM_CHAR) {
        const asked: isize = @bitCast(@intFromPtr(msg));
        const code: usize = @bitCast(win32.SendMessageW(msg.hwnd, win32.WM_GETDLGCODE, msg.wParam, asked));
        if (code & (win32.DLGC_WANTCHARS | win32.DLGC_WANTMESSAGE) != 0) return false;
    }
    _ = survey(p, 0);
    const label = plans.labelWithLetter(p.plan.children, p.stops, @truncate(msg.wParam)) orelse return false;
    _ = surveyStops(p);
    const next = plans.nextTabStop(p.plan.tab_order, p.stops, label, false) orelse return false;
    showFocus(p);
    giveFocus(p, next);
    return true;
}

// on an arrow key in a control that does not take the arrows, moves the
// focus within its group and clicks a radio button it comes to
fn arrow(p: *const Open, msg: *const win32.MSG) bool {
    if (msg.message != win32.WM_KEYDOWN) return false;
    const back = switch (msg.wParam) {
        @backingInt(win32.VK_LEFT), @backingInt(win32.VK_UP) => true,
        @backingInt(win32.VK_RIGHT), @backingInt(win32.VK_DOWN) => false,
        else => return false,
    };
    const asked: isize = @bitCast(@intFromPtr(msg));
    const code: usize = @bitCast(win32.SendMessageW(msg.hwnd, win32.WM_GETDLGCODE, msg.wParam, asked));
    if (code & (win32.DLGC_WANTARROWS | win32.DLGC_WANTMESSAGE) != 0) return false;
    const from = survey(p, 0);
    const next = plans.nextGroupItem(p.plan.children, p.stops, from, back) orelse return true;
    const window = p.children[next] orelse return true;
    showFocus(p);
    setFocus(window);
    const next_code: usize = @bitCast(win32.SendMessageW(window, win32.WM_GETDLGCODE, msg.wParam, asked));
    if (next_code & win32.DLGC_RADIOBUTTON != 0) {
        if (win32.SendMessageW(window, win32.BM_GETCHECK, 0, 0) != @backingInt(win32.BST_CHECKED)) _ = win32.SendMessageW(window, win32.BM_CLICK, 1, 0);
    } else if (next_code & win32.DLGC_HASSETSEL != 0) _ = win32.SendMessageW(window, win32.EM_SETSEL, 0, -1);
    return true;
}

fn bits(flags: win32.WINDOW_STYLE) u32 {
    return @bitCast(flags);
}

/// Registers the class of the preview's window
pub fn register(instance: ?win32.HINSTANCE, procedures: *const line.Procedures) void {
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = procedures.windows.get(.preview),
        .hInstance = instance,
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .hbrBackground = @as(win32.HBRUSH, @ptrFromInt(@as(usize, @backingInt(win32.COLOR_BTNFACE)) + 1)),
        .lpszClassName = class,
    }));
}

/// The menu bar of `items`, or null when there are none or it cannot be made
fn makeMenu(items: []const Form.menus.Item) ?win32.HMENU {
    if (items.len == 0) return null;
    const bar = win32.CreateMenu() orelse return null;
    var i: usize = 0;
    fill(bar, items, &i) catch {
        _ = win32.DestroyMenu(bar);
        return null;
    };
    return bar;
}

// adds the items from `i.*` at its depth to `menu`, and their submenus
fn fill(menu: win32.HMENU, items: []const Form.menus.Item, i: *usize) menus.AppendError!void {
    const depth = items[i.*].depth;
    while (i.* < items.len and items[i.*].depth == depth) {
        const item = items[i.*];
        const index = i.*;
        i.* += 1;
        if (item.separator) {
            try menus.appendSeparator(menu);
            continue;
        }
        var buf: [menus.max_label]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        w.writeAll(item.text) catch return error.TextTooLong;
        if (item.shortcut.key != .none) {
            w.writeByte('\t') catch return error.TextTooLong;
            keys.format(&w, item.shortcut) catch return error.TextTooLong;
        }
        const letter: ?u8 = if (item.letter == 0) null else item.letter;
        if (!Form.menus.opens(items, index)) {
            // no ID: a click does nothing
            try menus.appendItem(menu, 0, w.buffered(), letter);
            continue;
        }
        const sub = win32.CreatePopupMenu() orelse return error.AppendFailed;
        fill(sub, items, i) catch |err| {
            _ = win32.DestroyMenu(sub);
            return err;
        };
        menus.appendSubmenu(menu, sub, w.buffered(), letter) catch |err| {
            _ = win32.DestroyMenu(sub);
            return err;
        };
    }
}

// the status bars place themselves along the bottom; the anchored and docked controls follow the form's size
fn layOut(p: *Open, hwnd: win32.HWND) void {
    var bottom: i32 = 0;
    for (p.plan.children, p.children) |child, window| {
        if (child.kind != .statusbar) continue;
        _ = win32.SendMessageW(window, win32.WM_SIZE, 0, 0);
        var r: win32.RECT = undefined;
        if (child.style & bits(win32.WS_VISIBLE) != 0 and win32.GetWindowRect(window, &r) != 0) bottom += r.bottom - r.top;
    }
    var client: win32.RECT = undefined;
    if (win32.GetClientRect(hwnd, &client) == 0) return;
    plans.layOut(&p.plan, client.right, client.bottom, bottom, p.places);
    for (p.places, p.children) |place, window| {
        const r = place orelse continue;
        _ = win32.SetWindowPos(window, null, r.x, r.y, r.width, r.height, .{ .NOZORDER = 1, .NOACTIVATE = 1 });
    }
}

fn free(p: *Open) void {
    if (p.font) |f| _ = win32.DeleteObject(f);
    p.arena.deinit();
    p.gpa.destroy(p);
}

/// Shows the controls on the pages chosen of the tab controls, and of the
/// tab controls on those, and hides the others on their pages, as the
/// standard files do; the tab control `chosen` takes the focus of one hidden
fn showPages(p: *const Open, chosen: ?win32.HWND) void {
    const focus = win32.GetFocus();
    for (p.plan.children, p.children, 0..) |child, window, i| {
        if (child.tab == null) continue;
        var shown = !child.hidden;
        var at = i;
        // a loop of pages ends the walk
        for (p.plan.children) |_| {
            const c = p.plan.children[at];
            const owner = c.tab orelse break;
            if (!shown) break;
            shown = win32.SendMessageW(p.children[owner], win32.TCM_GETCURSEL, 0, 0) + 1 == c.page;
            at = owner;
        }
        if (!shown and focus != null and (focus == window or win32.IsChild(window, focus) != 0)) _ = win32.SetFocus(chosen);
        _ = win32.ShowWindow(window, if (shown) win32.SW_SHOWNA else win32.SW_HIDE);
    }
}

// checks the radio button `window`, which was clicked, and unchecks the
// others of its group, as the standard files do
fn checkRadio(p: *const Open, window: win32.HWND) void {
    const place = std.mem.findScalar(?win32.HWND, p.children, window) orelse return;
    if (p.plan.children[place].kind != .radio) return;
    for (p.plan.children, p.children, 0..) |child, w, i| {
        if (child.kind != .radio or child.group != p.plan.children[place].group) continue;
        _ = win32.SendMessageW(w, win32.BM_SETCHECK, @backingInt(if (i == place) win32.BST_CHECKED else win32.BST_UNCHECKED), 0);
    }
}

// the tab control on whose page the child `window` is, when it is drawn on the page
fn tabsBehind(p: *const Open, window: usize) ?win32.HWND {
    for (p.plan.children, p.children) |child, w| {
        if (w == null or @intFromPtr(w) != window) continue;
        return if (page_color.shows(child.kind)) p.children[child.tab orelse return null] else null;
    }
    return null;
}

// the preview a window is of, which it was made with (`lpCreateParams`)
fn fromWindow(hwnd: win32.HWND, msg: u32, lparam: win32.LPARAM) ?*Open {
    if (msg == win32.WM_NCCREATE) {
        const cs: *const win32.CREATESTRUCTW = @ptrFromInt(@as(usize, @bitCast(lparam)));
        _ = win32.SetWindowLongPtrW(hwnd, win32.GWLP_USERDATA, @bitCast(@intFromPtr(cs.lpCreateParams)));
    }
    const v: usize = @bitCast(win32.GetWindowLongPtrW(hwnd, win32.GWLP_USERDATA));
    return if (v == 0) null else @ptrFromInt(v);
}

/// What a message of the preview's window does
pub fn message(hwnd: win32.HWND, msg: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) win32.LRESULT {
    const p = fromWindow(hwnd, msg, lparam) orelse return win32.DefWindowProcW(hwnd, msg, wparam, lparam);
    switch (msg) {
        win32.WM_NCCREATE => p.hwnd = hwnd,
        win32.WM_SIZE => if (p.hwnd != null) layOut(p, hwnd),
        win32.WM_GETMINMAXINFO => if (p.hwnd != null and (p.plan.min_width > 0 or p.plan.min_height > 0)) {
            const limits: *win32.MINMAXINFO = @ptrFromInt(@as(usize, @bitCast(lparam)));
            var rect: win32.RECT = .{ .left = 0, .top = 0, .right = p.plan.min_width, .bottom = p.plan.min_height };
            _ = win32.AdjustWindowRectExForDpi(&rect, style, @intFromBool(win32.GetMenu(hwnd) != null), ex_style, win32.GetDpiForWindow(hwnd));
            if (p.plan.min_width > 0) limits.ptMinTrackSize.x = rect.right - rect.left;
            if (p.plan.min_height > 0) limits.ptMinTrackSize.y = rect.bottom - rect.top;
            return 0;
        },
        // the control that had the focus takes it back, as in the standard files
        win32.WM_ACTIVATE => {
            const focus = win32.GetFocus();
            if (@as(u16, @truncate(wparam)) == win32.WA_INACTIVE and win32.IsChild(hwnd, focus) != 0) p.focus = focus;
        },
        win32.WM_SETFOCUS => {
            const lost: ?win32.HWND = @ptrFromInt(wparam);
            const had = p.focus orelse lost;
            p.focus = null;
            if (had) |window| {
                const s: u32 = @bitCast(win32.GetWindowLongW(window, win32.GWL_STYLE));
                if (win32.IsChild(hwnd, window) != 0 and s & bits(win32.WS_VISIBLE) != 0) {
                    setFocus(window);
                    return 0;
                }
            }
            tab(p, false);
            return 0;
        },
        // the window takes the size Windows suggests; its controls keep theirs
        win32.WM_DPICHANGED => {
            const r: *const win32.RECT = @ptrFromInt(@as(usize, @bitCast(lparam)));
            _ = win32.SetWindowPos(hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top, .{ .NOZORDER = 1, .NOACTIVATE = 1 });
            return 0;
        },
        // a menu item's click comes from no window
        win32.WM_COMMAND => if (wparam >> 16 == win32.BN_CLICKED) {
            const from: ?win32.HWND = @ptrFromInt(@as(usize, @bitCast(lparam)));
            if (from) |window| checkRadio(p, window);
        },
        win32.WM_NOTIFY => {
            const header: *const win32.NMHDR = @ptrFromInt(@as(usize, @bitCast(lparam)));
            if (header.code == rstd.windows.commctrl.TCN_SELCHANGE) showPages(p, header.hwndFrom);
        },
        win32.WM_CTLCOLORSTATIC, win32.WM_CTLCOLORBTN => if (tabsBehind(p, @bitCast(lparam))) |tabs| {
            // it sets the text's color
            _ = win32.DefWindowProcW(hwnd, msg, wparam, lparam);
            return page_color.brush(@ptrFromInt(wparam), tabs);
        },
        win32.WM_ERASEBKGND, win32.WM_PRINTCLIENT => {
            const dc: ?win32.HDC = @ptrFromInt(wparam);
            if (page_color.asking(hwnd, dc)) |from| if (tabsBehind(p, @intFromPtr(from))) |tabs| {
                page_color.paint(dc, tabs);
                return 1;
            };
        },
        // the pictures let go of their images before their windows go
        win32.WM_DESTROY => for (p.plan.children, p.children) |child, window| {
            if (child.kind.info().shows_image) if (window) |w| images.set(w, child.kind, child.image, child.image, null);
        },
        win32.WM_NCDESTROY => {
            p.slot.* = null;
            free(p);
        },
        else => {},
    }
    return win32.DefWindowProcW(hwnd, msg, wparam, lparam);
}
