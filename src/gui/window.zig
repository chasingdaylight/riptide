//! RIPTIDE's window: the toolbox, the design surface and the properties
//! panel in one frame, its menu and its message loop

const std = @import("std");

const App = @import("App.zig");
const Session = @import("../designer/Session.zig");
const codegen = @import("../codegen/__root__.zig");
const kinds = @import("../form/kinds.zig");
const properties = @import("properties.zig");
const surface = @import("surface.zig");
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
    generate_c,
    generate_zig,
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
};
const toolbox_id = 50;

/// Opens the window, on the form at `form_path` if there is one, and
/// returns the program's exit code when it is closed
pub fn run(gpa: std.mem.Allocator, io: std.Io, form_path: ?[]const u8) error{OutOfMemory}!u8 {
    app.* = .{ .gpa = gpa, .io = io, .session = try .init(gpa, &App.new_form) };
    defer app.session.deinit();
    defer if (app.path) |path| gpa.free(path);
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
    surface.register(app.instance);
    properties.register(app.instance);
    var style = win32.WS_OVERLAPPEDWINDOW;
    style.CLIPCHILDREN = 1;
    if (win32.CreateWindowExW(.{}, frame_class, L("RIPTIDE"), style, win32.CW_USEDEFAULT, win32.CW_USEDEFAULT, 1100, 700, null, menu(), app.instance, null) == null) return 1;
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

fn menu() ?win32.HMENU {
    const bar = win32.CreateMenu();
    const file = win32.CreatePopupMenu();
    _ = win32.AppendMenuW(file, win32.MF_STRING, @backingInt(Command.new), L("&New form"));
    _ = win32.AppendMenuW(file, win32.MF_STRING, @backingInt(Command.open), L("&Open...\tCtrl+O"));
    _ = win32.AppendMenuW(file, win32.MF_STRING, @backingInt(Command.save), L("&Save\tCtrl+S"));
    _ = win32.AppendMenuW(file, win32.MF_STRING, @backingInt(Command.save_as), L("Save &as..."));
    _ = win32.AppendMenuW(file, win32.MF_SEPARATOR, 0, null);
    _ = win32.AppendMenuW(file, win32.MF_STRING, @backingInt(Command.exit), L("E&xit"));
    const edit = win32.CreatePopupMenu();
    _ = win32.AppendMenuW(edit, win32.MF_STRING, @backingInt(Command.undo), L("&Undo\tCtrl+Z"));
    _ = win32.AppendMenuW(edit, win32.MF_STRING, @backingInt(Command.redo), L("&Redo\tCtrl+Y"));
    _ = win32.AppendMenuW(edit, win32.MF_SEPARATOR, 0, null);
    _ = win32.AppendMenuW(edit, win32.MF_STRING, @backingInt(Command.delete), L("&Delete\tDel"));
    _ = win32.AppendMenuW(edit, win32.MF_STRING, @backingInt(Command.select_all), L("Select &all\tCtrl+A"));
    const generate_menu = win32.CreatePopupMenu();
    _ = win32.AppendMenuW(generate_menu, win32.MF_STRING, @backingInt(Command.generate_c), L("Write the form as &C"));
    _ = win32.AppendMenuW(generate_menu, win32.MF_STRING, @backingInt(Command.generate_zig), L("Write the form as &Zig"));
    _ = win32.AppendMenuW(bar, win32.MF_POPUP, @intFromPtr(file), L("&File"));
    _ = win32.AppendMenuW(bar, win32.MF_POPUP, @intFromPtr(edit), L("&Edit"));
    _ = win32.AppendMenuW(bar, win32.MF_POPUP, @intFromPtr(formatMenu()), L("F&ormat"));
    _ = win32.AppendMenuW(bar, win32.MF_POPUP, @intFromPtr(generate_menu), L("&Generate"));
    return bar;
}

// aligning and spacing the selected controls
fn formatMenu() ?win32.HMENU {
    const format = win32.CreatePopupMenu();
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.align_lefts), L("Align &lefts"));
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.align_centers), L("Align &centers"));
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.align_rights), L("Align &rights"));
    _ = win32.AppendMenuW(format, win32.MF_SEPARATOR, 0, null);
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.align_tops), L("Align &tops"));
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.align_middles), L("Align &middles"));
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.align_bottoms), L("Align &bottoms"));
    _ = win32.AppendMenuW(format, win32.MF_SEPARATOR, 0, null);
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.space_across), L("Space evenly &across"));
    _ = win32.AppendMenuW(format, win32.MF_STRING, @backingInt(Command.space_down), L("Space evenly &down"));
    return format;
}

/// Shows the form the session holds, after it was opened or replaced
fn shown() error{OutOfMemory}!void {
    try surface.rebuild();
    properties.refresh();
    app.showTitle();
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
    if (properties.owns(msg.hwnd)) {
        if (msg.wParam != @backingInt(win32.VK_RETURN)) return false;
        properties.apply();
        return true;
    }
    if (msg.hwnd != app.host) return false;
    switch (msg.wParam) {
        @backingInt(win32.VK_DELETE) => try surface.removeSelected(),
        @backingInt(win32.VK_LEFT) => try surface.nudge(-1, 0),
        @backingInt(win32.VK_RIGHT) => try surface.nudge(1, 0),
        @backingInt(win32.VK_UP) => try surface.nudge(0, -1),
        @backingInt(win32.VK_DOWN) => try surface.nudge(0, 1),
        @backingInt(win32.VK_ESCAPE) => {
            app.tool = null;
            _ = win32.SendMessageW(app.toolbox, win32.LB_SETCURSEL, 0, 0);
        },
        else => return false,
    }
    return true;
}

fn command(what: Command) error{OutOfMemory}!void {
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
        .generate_c => try generate(.c),
        .generate_zig => try generate(.zig),
        .exit => _ = win32.SendMessageW(app.frame, win32.WM_CLOSE, 0, 0),
        .delete => try surface.removeSelected(),
        .undo, .redo => {
            // a field being typed in counts as a change
            properties.apply();
            const done = if (what == .undo) try app.session.undo() else try app.session.redo();
            if (done) try shown();
        },
        .select_all => try surface.selectAll(),
        .align_lefts => try surface.alignSelected(.lefts),
        .align_centers => try surface.alignSelected(.centers),
        .align_rights => try surface.alignSelected(.rights),
        .align_tops => try surface.alignSelected(.tops),
        .align_middles => try surface.alignSelected(.middles),
        .align_bottoms => try surface.alignSelected(.bottoms),
        .space_across => try surface.spaceSelected(.across),
        .space_down => try surface.spaceSelected(.down),
    }
}

const align_commands = [_]Command{ .align_lefts, .align_centers, .align_rights, .align_tops, .align_middles, .align_bottoms };

// grays the entries that have nothing to work on
fn enableCommands(popup: ?win32.HMENU) void {
    const session = &app.session;
    enable(popup, .undo, session.canUndo());
    enable(popup, .redo, session.canRedo());
    enable(popup, .delete, session.selection.count() > 0);
    enable(popup, .select_all, session.controls.items.len > 0);
    for (align_commands) |what| enable(popup, what, session.canAlign());
    enable(popup, .space_across, session.canSpace());
    enable(popup, .space_down, session.canSpace());
}

fn enable(popup: ?win32.HMENU, what: Command, on: bool) void {
    _ = win32.EnableMenuItem(popup, @backingInt(what), if (on) win32.MF_ENABLED else win32.MF_GRAYED);
}

/// Saves the form, asking where when it has no file yet or `ask` is set.
/// Returns whether it was saved.
fn save(ask: bool) error{OutOfMemory}!bool {
    // a field being typed in counts
    properties.apply();
    if (ask or app.path == null) {
        const path = (try askPath(.save)) orelse return false;
        if (app.path) |old| app.gpa.free(old);
        app.path = path;
    }
    const saved = try app.save();
    app.showTitle();
    return saved;
}

fn generate(language: codegen.Language) error{OutOfMemory}!void {
    if (!try save(false)) return;
    _ = try app.generate(language);
}

/// Whether the form may be replaced: it has no unsaved changes, or the
/// user saved them or gave them up
fn settled() error{OutOfMemory}!bool {
    properties.apply();
    if (!app.session.dirty()) return true;
    var style = win32.MB_YESNOCANCEL;
    style.ICONQUESTION = 1;
    const answer = win32.MessageBoxW(app.frame, L("Save the changes to the form?"), L("RIPTIDE"), style);
    if (answer == win32.IDCANCEL) return false;
    if (answer == win32.IDYES) return save(false);
    return true;
}

/// Asks for a form file to open or to save to; the path is allocated with
/// the app's allocator, and null when the user chose none
fn askPath(mode: enum { open, save }) error{OutOfMemory}!?[]u8 {
    var buf: [1024:0]u16 = @splat(0);
    var ofn = std.mem.zeroInit(win32.OPENFILENAMEW, .{
        .lStructSize = @sizeOf(win32.OPENFILENAMEW),
        .hwndOwner = app.frame,
        .lpstrFilter = L("RIPTIDE forms (*.rform)\x00*.rform\x00All files\x00*.*\x00"),
        .lpstrFile = &buf,
        .nMaxFile = buf.len,
        .lpstrDefExt = L("rform"),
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
    return std.unicode.utf16LeToUtf8Alloc(app.gpa, std.mem.sliceTo(&buf, 0)) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        // a file name that is not Unicode cannot be opened through std
        else => null,
    };
}

fn layout(hwnd: win32.HWND) void {
    var rect = std.mem.zeroes(win32.RECT);
    _ = win32.GetClientRect(hwnd, &rect);
    const left = app.scale(toolbox_width);
    const right = app.scale(properties_width);
    _ = win32.MoveWindow(app.toolbox, 0, 0, left, rect.bottom, 1);
    _ = win32.MoveWindow(app.surface, left, 0, @max(rect.right - left - right, 0), rect.bottom, 1);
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
            surface.create(hwnd);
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
                app.tool = if (chosen <= 0) null else @fromBackingInt(@intCast(chosen - 1));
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
