//! RIPTIDE's window: the toolbox, the design surface and the properties
//! panel in one frame, its menu and its message loop

const std = @import("std");

const App = @import("App.zig");
const Host = @import("Host.zig");
const clipboard = @import("clipboard.zig");
const files = @import("../code/files.zig");
const geometry = @import("../designer/geometry.zig");
const kinds = @import("../form/kinds.zig");
const menus = @import("rstd").windows.menu;
const properties = @import("properties.zig");
const surface = @import("surface.zig");
const tab_order_mode = @import("../designer/tab_order_mode.zig");
const win32 = @import("rstd").win32.everything;

const L = win32.L;
const app = &App.app;

const frame_class = L("RiptideFrame");
const toolbox_width = 150;
const properties_width = 244;

const Command = enum(u16) {
    new = 1,
    open,
    save,
    save_as,
    exit,
    delete,
    undo,
    redo,
    select_all,
    align_lefts,
    align_centers,
    align_rights,
    align_tops,
    align_middles,
    align_bottoms,
    space_across,
    space_down,
    cut,
    copy,
    paste,
    duplicate,
    bring_to_front,
    send_to_back,
    bring_forward,
    send_backward,
    tab_order,
};
const toolbox_id = 50;

/// Opens the window, on the form at `form_path` if there is one, and
/// returns the program's exit code when it is closed
pub fn run(gpa: std.mem.Allocator, io: std.Io, form_path: ?[]const u8) error{OutOfMemory}!u8 {
    app.* = .{ .gpa = gpa, .io = io, .design = try .initNew(gpa) };
    defer app.design.deinit();
    defer surface.unregister();
    defer if (app.host) |h| h.destroy();
    // a console that was made for this program alone is of no use to a window
    var ids: [2]u32 = undefined;
    if (win32.GetConsoleProcessList(&ids, ids.len) == 1) _ = win32.FreeConsole();

    app.instance = win32.GetModuleHandleW(null);
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .lpfnWndProc = frameProc,
        .hInstance = app.instance,
        .hIcon = win32.LoadIconW(null, win32.IDI_APPLICATION),
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .hbrBackground = win32.GetSysColorBrush(win32.COLOR_BTNFACE),
        .lpszClassName = frame_class,
    }));
    // the window classes of the common controls a form may show
    _ = win32.InitCommonControlsEx(&.{ .dwSize = @sizeOf(win32.INITCOMMONCONTROLSEX), .dwICC = .{ .PROGRESS_CLASS = 1, .BAR_CLASSES = 1, .DATE_CLASSES = 1, .LISTVIEW_CLASSES = 1, .TREEVIEW_CLASSES = 1 } });
    surface.register(app.instance);
    properties.register(app.instance);
    var style = win32.WS_OVERLAPPEDWINDOW;
    style.CLIPCHILDREN = 1;
    if (win32.CreateWindowExW(.{}, frame_class, L("RIPTIDE"), style, win32.CW_USEDEFAULT, win32.CW_USEDEFAULT, 1100, 700, null, menu() catch return 1, app.instance, null) == null) return 1;
    if (app.host == null) return 1;
    if (form_path) |path| _ = try app.open(path);
    try shown();
    _ = win32.ShowWindow(app.frame, win32.SW_SHOWDEFAULT);
    _ = win32.UpdateWindow(app.frame);

    var msg: win32.MSG = undefined;
    while (win32.GetMessageW(&msg, null, 0, 0) > 0) {
        if (msg.message == win32.WM_KEYDOWN and try key(&msg)) continue;
        _ = win32.TranslateMessage(&msg);
        _ = win32.DispatchMessageW(&msg);
    }
    return @intCast(msg.wParam & 0xff);
}

fn menu() menus.AppendError!win32.HMENU {
    const bar = win32.CreateMenu() orelse return error.AppendFailed;
    const file = win32.CreatePopupMenu() orelse return error.AppendFailed;
    try menus.appendItem(file, @backingInt(Command.new), "New form", 'n');
    try menus.appendItem(file, @backingInt(Command.open), "Open...\tCtrl+O", 'o');
    try menus.appendItem(file, @backingInt(Command.save), "Save\tCtrl+S", 's');
    try menus.appendItem(file, @backingInt(Command.save_as), "Save as...", 'a');
    try menus.appendSeparator(file);
    try menus.appendItem(file, @backingInt(Command.exit), "Exit", 'x');
    const edit = win32.CreatePopupMenu() orelse return error.AppendFailed;
    try menus.appendItem(edit, @backingInt(Command.undo), "Undo\tCtrl+Z", 'u');
    try menus.appendItem(edit, @backingInt(Command.redo), "Redo\tCtrl+Y", 'r');
    try menus.appendSeparator(edit);
    try menus.appendItem(edit, @backingInt(Command.cut), "Cut\tCtrl+X", 't');
    try menus.appendItem(edit, @backingInt(Command.copy), "Copy\tCtrl+C", 'c');
    try menus.appendItem(edit, @backingInt(Command.paste), "Paste\tCtrl+V", 'p');
    try menus.appendItem(edit, @backingInt(Command.duplicate), "Duplicate\tCtrl+D", 'l');
    try menus.appendItem(edit, @backingInt(Command.delete), "Delete\tDel", 'd');
    try menus.appendItem(edit, @backingInt(Command.select_all), "Select all\tCtrl+A", 'a');
    try menus.appendSubmenu(bar, file, "File", 'f');
    try menus.appendSubmenu(bar, edit, "Edit", 'e');
    try menus.appendSubmenu(bar, try formatMenu(), "Format", 'o');
    return bar;
}

// aligning, spacing and ordering the selected controls, and the tab order
fn formatMenu() menus.AppendError!win32.HMENU {
    const format = win32.CreatePopupMenu() orelse return error.AppendFailed;
    try menus.appendItem(format, @backingInt(Command.align_lefts), "Align lefts", 'l');
    try menus.appendItem(format, @backingInt(Command.align_centers), "Align centers", 'c');
    try menus.appendItem(format, @backingInt(Command.align_rights), "Align rights", 'r');
    try menus.appendSeparator(format);
    try menus.appendItem(format, @backingInt(Command.align_tops), "Align tops", 't');
    try menus.appendItem(format, @backingInt(Command.align_middles), "Align middles", 'm');
    try menus.appendItem(format, @backingInt(Command.align_bottoms), "Align bottoms", 'b');
    try menus.appendSeparator(format);
    try menus.appendItem(format, @backingInt(Command.space_across), "Space evenly across", 'a');
    try menus.appendItem(format, @backingInt(Command.space_down), "Space evenly down", 'd');
    try menus.appendSeparator(format);
    try menus.appendItem(format, @backingInt(Command.bring_to_front), "Bring to front", 'f');
    try menus.appendItem(format, @backingInt(Command.send_to_back), "Send to back", 's');
    try menus.appendItem(format, @backingInt(Command.bring_forward), "Bring forward", 'w');
    try menus.appendItem(format, @backingInt(Command.send_backward), "Send backward", 'k');
    try menus.appendSeparator(format);
    try menus.appendItem(format, @backingInt(Command.tab_order), "Tab order", 'o');
    return format;
}

/// The design surface, which the frame makes
fn host() *Host {
    // zwanzig-disable-next-line optional-unwrap -- `run` returns when the frame did not make it
    return app.host.?;
}

/// Shows the form the session holds, after it was opened, replaced or changed
pub fn shown() error{OutOfMemory}!void {
    app.design.changed();
    try surface.show(host());
    properties.refresh();
    app.showTitle();
}

// what the surface changed: the properties, the title and the toolbox
fn onChange(_: *Host) void {
    properties.refresh();
    app.showTitle();
    const tool: usize = if (app.design.tool) |kind| @as(usize, @backingInt(kind)) + 1 else 0;
    _ = win32.SendMessageW(app.toolbox, win32.LB_SETCURSEL, tool, 0);
}

// a command on the selection, unless the mouse is busy with it; a field
// being typed in counts first
fn ready() bool {
    if (surface.busy(host())) return false;
    properties.apply();
    return true;
}

/// The keys the window takes before its controls see them. Returns whether it took the key.
fn key(msg: *const win32.MSG) error{OutOfMemory}!bool {
    const ctrl = win32.GetKeyState(@backingInt(win32.VK_CONTROL)) < 0;
    if (ctrl and msg.wParam == 'S') {
        try command(.save);
        return true;
    }
    if (ctrl and msg.wParam == 'O') {
        try command(.open);
        return true;
    }
    // a field of the properties undoes its own typing
    if (ctrl and !properties.owns(msg.hwnd) and (msg.wParam == 'Z' or msg.wParam == 'Y')) {
        const shift = win32.GetKeyState(@backingInt(win32.VK_SHIFT)) < 0;
        try command(if (msg.wParam == 'Z' and !shift) .undo else .redo);
        return true;
    }
    // a field of the properties selects its own text
    if (ctrl and !properties.owns(msg.hwnd) and msg.wParam == 'A') {
        try command(.select_all);
        return true;
    }
    // and has its own clipboard
    if (ctrl and !properties.owns(msg.hwnd)) {
        const what: ?Command = switch (msg.wParam) {
            'X' => .cut,
            'C' => .copy,
            'V' => .paste,
            'D' => .duplicate,
            else => null,
        };
        if (what) |w| {
            try command(w);
            return true;
        }
    }
    if (properties.owns(msg.hwnd)) {
        if (msg.wParam != @backingInt(win32.VK_RETURN)) return false;
        properties.apply();
        return true;
    }
    if (msg.hwnd != host().client) return false;
    switch (msg.wParam) {
        @backingInt(win32.VK_DELETE) => try command(.delete),
        @backingInt(win32.VK_LEFT) => try nudge(-1, 0),
        @backingInt(win32.VK_RIGHT) => try nudge(1, 0),
        @backingInt(win32.VK_UP) => try nudge(0, -1),
        @backingInt(win32.VK_DOWN) => try nudge(0, 1),
        @backingInt(win32.VK_ESCAPE) => {
            tab_order_mode.leave(&app.design);
            app.design.tool = null;
            try shown();
            onChange(host());
        },
        else => return false,
    }
    return true;
}

// moves the selected controls by `dx` and `dy` steps of the grid
fn nudge(dx: i32, dy: i32) error{OutOfMemory}!void {
    if (!ready()) return;
    try app.design.session.moveSelected(dx * geometry.grid, dy * geometry.grid);
    try shown();
}

fn command(what: Command) error{OutOfMemory}!void {
    if (app.design.tab_order and !inTabOrder(what)) return;
    const session = &app.design.session;
    switch (what) {
        .new => if (try settled()) {
            try app.reset();
            try shown();
        },
        .open => if (try settled()) {
            const path = (try askPath(.open)) orelse return;
            defer app.gpa.free(path);
            if (try app.open(path)) try shown();
        },
        .save => _ = try save(false),
        .save_as => _ = try save(true),
        .exit => _ = win32.SendMessageW(app.frame, win32.WM_CLOSE, 0, 0),
        .delete => if (ready()) {
            try session.removeSelected();
            try shown();
        },
        .undo, .redo => {
            // a field being typed in counts as a change
            properties.apply();
            const done = if (what == .undo) try session.undo() else try session.redo();
            // the step's selection would not show in tab-order mode
            if (app.design.tab_order) session.selectNone();
            if (done) try shown();
        },
        .select_all => if (ready()) {
            try session.selectAll();
            try shown();
        },
        .align_lefts, .align_centers, .align_rights, .align_tops, .align_middles, .align_bottoms => if (ready()) {
            try session.alignSelected(switch (what) {
                .align_lefts => .lefts,
                .align_centers => .centers,
                .align_rights => .rights,
                .align_tops => .tops,
                .align_middles => .middles,
                else => .bottoms,
            });
            try shown();
        },
        .space_across, .space_down => if (ready()) {
            try session.spaceSelected(if (what == .space_across) .across else .down);
            try shown();
        },
        .cut => try clipboard.cut(),
        .copy => _ = try clipboard.copy(),
        .paste => try clipboard.paste(),
        .duplicate => try clipboard.duplicate(),
        .bring_to_front, .send_to_back, .bring_forward, .send_backward => if (ready()) {
            try session.restack(switch (what) {
                .bring_to_front => .front,
                .send_to_back => .back,
                .bring_forward => .forward,
                else => .backward,
            });
            try shown();
        },
        .tab_order => {
            tab_order_mode.toggle(&app.design);
            try shown();
        },
    }
}

// what tab-order mode leaves to do: it shows no selection
fn inTabOrder(what: Command) bool {
    return switch (what) {
        .new, .open, .save, .save_as, .exit, .undo, .redo, .tab_order => true,
        else => false,
    };
}

const order_commands = [_]Command{ .bring_to_front, .send_to_back, .bring_forward, .send_backward };
const align_commands = [_]Command{ .align_lefts, .align_centers, .align_rights, .align_tops, .align_middles, .align_bottoms };

// grays the entries that have nothing to work on
fn enableCommands(popup: ?win32.HMENU) void {
    const session = &app.design.session;
    enable(popup, .undo, session.canUndo());
    enable(popup, .redo, session.canRedo());
    enable(popup, .delete, session.selection.count() > 0);
    for ([_]Command{ .cut, .copy, .duplicate }) |what| enable(popup, what, session.selection.count() > 0);
    enable(popup, .paste, clipboard.hasText());
    enable(popup, .select_all, session.controls.items.len > 0);
    for (align_commands) |what| enable(popup, what, session.canAlign());
    enable(popup, .space_across, session.canSpace());
    enable(popup, .space_down, session.canSpace());
    for (order_commands) |what| enable(popup, what, session.selection.count() > 0);
    // a mode of its own leaves the rest gray
    if (app.design.tab_order) {
        for (std.enums.values(Command)) |what| {
            if (!inTabOrder(what)) enable(popup, what, false);
        }
    }
    _ = win32.CheckMenuItem(popup, @backingInt(Command.tab_order), if (app.design.tab_order) @bitCast(win32.MF_CHECKED) else 0);
}

fn enable(popup: ?win32.HMENU, what: Command, on: bool) void {
    _ = win32.EnableMenuItem(popup, @backingInt(what), if (on) win32.MF_ENABLED else win32.MF_GRAYED);
}

/// Saves the form, asking where when it has no file yet or `ask` is set.
/// Returns whether it was saved.
fn save(ask: bool) error{OutOfMemory}!bool {
    // a field being typed in counts
    properties.apply();
    if (ask or app.design.where == null) {
        const path = (try askPath(.save)) orelse return false;
        defer app.gpa.free(path);
        if (!try app.saveTo(path)) return false;
    }
    const saved = try app.save();
    app.showTitle();
    return saved;
}

/// Whether the form may be replaced: it has no unsaved changes, or the
/// user saved them or gave them up
fn settled() error{OutOfMemory}!bool {
    // a drag must not reach into the form that replaces this one
    surface.finish(host());
    properties.apply();
    if (!app.design.session.dirty()) return true;
    var style = win32.MB_YESNOCANCEL;
    style.ICONQUESTION = 1;
    const answer = win32.MessageBoxW(app.frame, L("Save the changes to the form?"), L("RIPTIDE"), style);
    if (answer == win32.IDCANCEL) return false;
    if (answer == win32.IDYES) return save(false);
    return true;
}

// what a new form's files end with, by the filter chosen when saving
const save_endings = [_][]const u8{ ".form.zig", ".form.c" };

/// Asks for a form's file to open or to save to; the path is allocated
/// with the app's allocator, and null when the user chose none. A name
/// saved to without a form's ending gets that of the filter chosen.
fn askPath(mode: enum { open, save }) error{OutOfMemory}!?[]u8 {
    var buf: [1024:0]u16 = @splat(0);
    var ofn = std.mem.zeroInit(win32.OPENFILENAMEW, .{
        .lStructSize = @sizeOf(win32.OPENFILENAMEW),
        .hwndOwner = app.frame,
        .lpstrFilter = switch (mode) {
            .open => L("Forms (*.form.zig, *.form.c, *.form.h)\x00*.form.zig;*.form.c;*.form.h\x00All files\x00*.*\x00"),
            .save => L("Zig form (*.form.zig)\x00*.form.zig\x00C form (*.form.c and .h)\x00*.form.c\x00"),
        },
        .lpstrFile = &buf,
        .nMaxFile = buf.len,
        .Flags = switch (mode) {
            .open => win32.OPEN_FILENAME_FLAGS{ .FILEMUSTEXIST = 1, .PATHMUSTEXIST = 1 },
            .save => win32.OPEN_FILENAME_FLAGS{ .OVERWRITEPROMPT = 1, .PATHMUSTEXIST = 1 },
        },
    });
    const chosen = switch (mode) {
        .open => win32.GetOpenFileNameW(&ofn),
        .save => win32.GetSaveFileNameW(&ofn),
    };
    if (chosen == 0) return null;
    const path = std.unicode.utf16LeToUtf8Alloc(app.gpa, std.mem.sliceTo(&buf, 0)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // a file name that is not Unicode cannot be opened through std
        else => return null,
    };
    if (mode == .open or files.isFormFile(path)) return path;
    defer app.gpa.free(path);
    const ending = save_endings[@min(ofn.nFilterIndex -| 1, save_endings.len - 1)];
    const named = try std.mem.concat(app.gpa, u8, &.{ path, ending });
    // the dialog asked about the name without its ending
    std.Io.Dir.cwd().access(app.io, named, .{}) catch return named;
    const question = try app.gpa.print("{s} exists. Replace it?", .{named});
    defer app.gpa.free(question);
    const wide = try app.wide(question);
    defer app.gpa.free(wide);
    var style = win32.MB_YESNO;
    style.ICONQUESTION = 1;
    if (win32.MessageBoxW(app.frame, wide, L("RIPTIDE"), style) == win32.IDYES) return named;
    app.gpa.free(named);
    return null;
}

fn layout(hwnd: win32.HWND) void {
    var rect = std.mem.zeroes(win32.RECT);
    _ = win32.GetClientRect(hwnd, &rect);
    const left = app.scale(toolbox_width);
    const right = app.scale(properties_width);
    _ = win32.MoveWindow(app.toolbox, 0, 0, left, rect.bottom, 1);
    _ = win32.MoveWindow(host().surface, left, 0, @max(rect.right - left - right, 0), rect.bottom, 1);
    _ = win32.MoveWindow(app.properties, rect.right - right, 0, right, rect.bottom, 1);
}

fn frameProc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_CREATE => {
            app.frame = hwnd;
            app.dpi = win32.GetDpiForWindow(hwnd);
            app.font = win32.CreateFontW(-win32.MulDiv(9, @intCast(app.dpi), 72), 0, 0, 0, 400, 0, 0, 0, @backingInt(win32.DEFAULT_CHARSET), 0, 0, @backingInt(win32.CLEARTYPE_QUALITY), 0, L("Segoe UI"));
            app.toolbox = win32.CreateWindowExW(.{}, L("LISTBOX"), null, @bitCast(@as(u32, @bitCast(win32.WINDOW_STYLE{ .CHILD = 1, .VISIBLE = 1, .VSCROLL = 1 })) | win32.LBS_NOTIFY | win32.LBS_NOINTEGRALHEIGHT), 0, 0, 0, 0, hwnd, @ptrFromInt(toolbox_id), app.instance, null);
            _ = win32.SendMessageW(app.toolbox, win32.WM_SETFONT, @intFromPtr(app.font), 1);
            _ = win32.SendMessageW(app.toolbox, win32.LB_ADDSTRING, 0, @bitCast(@intFromPtr(L("Pointer"))));
            for (@typeInfo(kinds.Kind).@"enum".field_names) |name| {
                const kind = std.meta.stringToEnum(kinds.Kind, name) orelse continue;
                const label = std.unicode.utf8ToUtf16LeAllocZ(app.gpa, kind.info().label) catch continue;
                defer app.gpa.free(label);
                _ = win32.SendMessageW(app.toolbox, win32.LB_ADDSTRING, 0, @bitCast(@intFromPtr(label.ptr)));
            }
            _ = win32.SendMessageW(app.toolbox, win32.LB_SETCURSEL, 0, 0);
            const h = Host.create(app.gpa, app.instance, hwnd, &app.design, onChange) catch return -1;
            h.takes_focus = true;
            _ = win32.ShowWindow(h.surface, win32.SW_SHOWNA);
            app.host = h;
            properties.create(hwnd);
            return 0;
        },
        win32.WM_SIZE => {
            layout(hwnd);
            return 0;
        },
        win32.WM_COMMAND => {
            const id: u16 = @truncate(wparam);
            const code: u16 = @truncate(wparam >> 16);
            if (id == toolbox_id) {
                if (code != win32.LBN_SELCHANGE) return 0;
                const chosen = win32.SendMessageW(app.toolbox, win32.LB_GETCURSEL, 0, 0);
                // the first entry is the pointer; the kinds follow in their order
                app.design.tool = if (chosen <= 0) null else @fromBackingInt(@intCast(chosen - 1));
                return 0;
            }
            const what = std.enums.fromInt(Command, id) orelse return 0;
            command(what) catch app.alert("Out of memory.");
            return 0;
        },
        win32.WM_INITMENUPOPUP => {
            enableCommands(@ptrFromInt(wparam));
            return 0;
        },
        win32.WM_CLOSE => {
            const may = settled() catch true;
            if (may) _ = win32.DestroyWindow(hwnd);
            return 0;
        },
        win32.WM_DESTROY => {
            win32.PostQuitMessage(0);
            return 0;
        },
        else => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
    }
}
