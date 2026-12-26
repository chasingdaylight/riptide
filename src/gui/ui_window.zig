//! `riptide ui`: a window whose whole client area the interface draws on,
//! through Vulkan where it can (`gpu_frame.zig`, #494) and on rgl's
//! software surface elsewhere; it shows the IDE's window frame (`src/ide`),
//! which it reaches through one table of functions alone (`table.zig`, #781).
//! Frames run in `WM_PAINT`, for input, a resize or an animation, and draw
//! and present only what changed; between them the loop sleeps in
//! `GetMessageW`.
//!
//! The message handling follows `w32_wm_wnd_proc`
//! (`src/win32/window_manager/win32_window_manager.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");

const GpuFrame = @import("gpu_frame.zig");
const current = @import("current.zig");
const Lasting = @import("Lasting.zig");
const Live = @import("live.zig");
const line = @import("table.zig");
const procedures = @import("procedures.zig");

const Profile = @import("../ide/terminal/Profiles.zig").Profile;
const font = rstd.rgl.font.cache;
const present = rstd.windows.present;
const rgl = rstd.rgl;
const win32 = rstd.win32.everything;
const Allocator = std.mem.Allocator;
const L = win32.L;

const class = L("RiptideUi");
/// Asks whether to save what tabs show before they close (`askClose`).
/// Posted, since a message box is not shown while painting.
const ask_close = win32.WM_APP + 1;
/// Sent by the threads that run processes for the project when they have
/// something for the interface.
const wake_message = win32.WM_APP + 2;
/// Writes the next frame drawn on the GPU to `RIPTIDE_CAPTURE` with the
/// number `wParam` and `.png` after it, and with `-shown.png` as presented,
/// for checks: `PrintWindow` leaves a swap chain out.
const capture_message = win32.WM_APP + 3;
/// The timer of a frame a view asked for later (`Frame.redraw_in_us`).
const redraw_timer: usize = 1;
/// The timer that lets the message loop look for a new interface, and how
/// often in milliseconds (`live.zig`).
const live_timer: usize = 2;
const live_ms = 250;

const Window = struct {
    gpa: Allocator,
    hwnd: win32.HWND,
    io: std.Io,
    ui: *line.Handle,
    frame_arena: std.heap.ArenaAllocator,
    /// As large as the client area at the last frame.
    surface: rgl.Surface,
    /// The surface's pixels blue first, for GDI.
    bgra: []u8 = &.{},
    /// What of the surface the last frame drew, so that the next draws only what changed.
    damage: rgl.drawlist.Damage = .empty,
    cursor: [*:0]align(1) const u16 = win32.IDC_ARROW,
    /// The frames on the GPU, while it draws them.
    gpu: ?GpuFrame = null,
    /// Where `capture_message` writes.
    capture: ?[]const u8 = null,
    failure: ?anyerror = null,
};

var window: Window = undefined;

/// Opens the window and returns the program's exit code when it is
/// closed; says on `out` which font is missing, if one is. The layout and
/// the key bindings are read from the user's file at `user_path` and
/// written back to it at the end, with the theme and the fonts, which are
/// read from it too. The folder `project` is opened as the project, and
/// the file `open` is shown in a tab. The debugger keeps its RDIs in
/// `rdis_dir`, and has none without it; the packages are in `local_dir`
/// (RIPTIDE's local folder), none without it. The terminal's profiles
/// found installed are `profiles`; they start with the variables of
/// `environ`, to which a tab adds its own. `_NT_SYMBOL_PATH`'s value gives the
/// symbol path where the user file has none.
pub fn run(gpa: Allocator, io: std.Io, out: *std.Io.Writer, user_path: ?[]const u8, project: ?[]const u8, open: ?[]const u8, rdis_dir: ?[]const u8, local_dir: ?[]const u8, profiles: []const Profile, environ: *const std.process.Environ.Map, nt_symbol_path: ?[]const u8) !u8 {
    var live_arena: std.heap.ArenaAllocator = .init(gpa);
    defer live_arena.deinit();
    var live: if (current.hot_reload) Live else void = if (current.hot_reload) Live.init(gpa, live_arena.allocator(), io) catch |err| {
        try out.print("riptide: riptide-ui.dll, the interface, {s}\n", .{switch (err) {
            error.NoInterface => "could not be loaded",
            error.OtherInterface => "was not built with this program",
            error.OutOfMemory => return err,
        }});
        return 1;
    } else {};
    var cache: font.Cache = .init(gpa);
    defer cache.deinit();
    // after the fallback fonts the frame opens (`ide.fallback_fonts`)
    cache.useSystemFallback(io) catch {};
    var lasting: Lasting = .init(gpa, io, environ, rdis_dir, wake);
    // after the interface, whose debugger ends what is in its job first
    defer lasting.deinit();
    const starters = lasting.starters();
    var made: line.Made = .{};
    const start: line.Start = .{
        .gpa = gpa,
        .io = io,
        .cache = &cache,
        .environ = environ,
        .wake = .{ .func = wake },
        .procedures = &procedures.all,
        .starters = &starters,
        .user_path = user_path,
        .project = project,
        .open = open,
        .profiles = profiles,
        .local_dir = local_dir,
        .nt_symbol_path = nt_symbol_path,
    };
    switch (current.table.make(&start, &made)) {
        .ok => {},
        .out_of_memory => return error.OutOfMemory,
        .failed => {
            if (made.no_font) |f| {
                try out.print("riptide: a font is missing; the window needs Segoe UI ({s}) and Consolas ({s})\n", .{ f.main, f.code });
                return 1;
            }
            try out.print("riptide: the window could not be made: {s}\n", .{made.failure});
            return error.InterfaceFailed;
        },
    }
    // another one after a reload that changed the layout of what it keeps
    var handle = made.handle orelse return error.InterfaceFailed;
    defer current.table.end(handle);
    if (made.bad_font) |p| try out.print("riptide: the font {s} could not be read; the default is used\n", .{p});
    window = .{
        .gpa = gpa,
        .io = io,
        .hwnd = undefined,
        .ui = handle,
        .frame_arena = .init(gpa),
        .surface = try .init(gpa, 1, 1, .{ .sw = .{} }),
        .capture = environ.get("RIPTIDE_CAPTURE"),
    };
    defer {
        if (window.gpu) |*g| g.close(gpa);
        window.surface.deinit(gpa);
        window.damage.deinit(gpa);
        gpa.free(window.bgra);
        window.frame_arena.deinit();
    }
    // a console that was made for this program alone is of no use to a window
    var ids: [2]u32 = undefined;
    if (win32.GetConsoleProcessList(&ids, ids.len) == 1) _ = win32.FreeConsole();

    const instance = win32.GetModuleHandleW(null);
    _ = win32.RegisterClassExW(&std.mem.zeroInit(win32.WNDCLASSEXW, .{
        .cbSize = @sizeOf(win32.WNDCLASSEXW),
        .style = win32.WNDCLASS_STYLES{ .HREDRAW = 1, .VREDRAW = 1 },
        .lpfnWndProc = wndProc,
        .hInstance = instance,
        .hIcon = win32.LoadIconW(null, win32.IDI_APPLICATION),
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .lpszClassName = class,
    }));
    window.hwnd = win32.CreateWindowExW(.{}, class, L("RIPTIDE"), @bitCast(@as(u32, @bitCast(win32.WS_OVERLAPPEDWINDOW)) | @as(u32, @bitCast(win32.WS_CLIPCHILDREN))), win32.CW_USEDEFAULT, win32.CW_USEDEFAULT, 1280, 800, null, null, instance, null) orelse return 1;
    if (made.renderer != .software) openGpu(instance, made.renderer);
    // once the window is there for the debugger's threads to wake
    try check(current.table.windowMade(handle, window.hwnd));
    _ = win32.ShowWindow(window.hwnd, win32.SW_SHOWDEFAULT);

    if (current.hot_reload) _ = win32.SetTimer(window.hwnd, live_timer, live_ms, null);

    var msg: win32.MSG = undefined;
    while (win32.GetMessageW(&msg, null, 0, 0) > 0) {
        if (current.table.dialogMessage(handle, &msg)) continue;
        _ = win32.TranslateMessage(&msg);
        _ = win32.DispatchMessageW(&msg);
        // not while the mouse holds something
        if (current.hot_reload and msg.message == win32.WM_TIMER and msg.wParam == live_timer and win32.GetCapture() == null) {
            const said = live.look(&start, &window.ui, window.hwnd);
            handle = window.ui;
            if (said) |text| {
                current.table.status(handle, &text);
                redraw(window.hwnd);
            }
        }
    }
    var unsaved: ?[]const u8 = null;
    try check(current.table.save(handle, &unsaved));
    if (unsaved) |name| try out.print("riptide: the settings were not saved to {s}: {s}\n", .{ user_path orelse "", name });
    if (window.failure) |err| if (err == error.InterfaceFailed) {
        var name: []const u8 = "";
        current.table.failure(handle, &name);
        try out.print("riptide: the window was closed by an error: {s}\n", .{name});
    };
    if (window.failure) |err| return err;
    return @intCast(msg.wParam & 0xff);
}

/// An error of this side for what the interface answered.
fn check(result: line.Result) error{ OutOfMemory, InterfaceFailed }!void {
    return switch (result) {
        .ok => {},
        .out_of_memory => error.OutOfMemory,
        .failed => error.InterfaceFailed,
    };
}

fn wndProc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_PAINT => {
            frame(hwnd) catch |err| {
                window.failure = err;
                _ = win32.DestroyWindow(hwnd);
            };
            return 0;
        },
        win32.WM_ERASEBKGND => return 1,
        wake_message => {
            redraw(hwnd);
            return 0;
        },
        win32.WM_TIMER => if (wparam == live_timer) {
            return 0;
        } else if (wparam == redraw_timer) {
            _ = win32.KillTimer(hwnd, redraw_timer);
            redraw(hwnd);
            return 0;
        },
        capture_message => {
            capture(wparam) catch |err| status("The frame was not captured ({s})", err);
            return 0;
        },
        ask_close => {
            askClose(hwnd) catch |err| {
                window.failure = err;
                _ = win32.DestroyWindow(hwnd);
            };
            return 0;
        },
        win32.WM_CLOSE => {
            takeIn(hwnd) catch |err| {
                window.failure = err;
                _ = win32.DestroyWindow(hwnd);
                return 0;
            };
            if (!current.table.mayClose(window.ui)) {
                // the question is in the window, which must be seen
                if (win32.IsIconic(hwnd) != 0) _ = win32.ShowWindow(hwnd, win32.SW_RESTORE);
                redraw(hwnd);
                return 0;
            }
            const may = settled(hwnd) catch |err| blk: {
                window.failure = err;
                break :blk true;
            };
            if (may) _ = win32.DestroyWindow(hwnd);
            return 0;
        },
        win32.WM_DESTROY => {
            current.table.windowGoing(window.ui);
            win32.PostQuitMessage(0);
            return 0;
        },
        // Windows ends the program once this returns
        win32.WM_ENDSESSION => {
            if (wparam != 0) {
                // what is there already is kept all the same
                takeIn(hwnd) catch {};
                var unsaved: ?[]const u8 = null;
                _ = current.table.save(window.ui, &unsaved);
            }
            return 0;
        },
        // the surfaces set their own
        win32.WM_SETCURSOR => if (wparam == @intFromPtr(hwnd) and lparam & 0xffff == win32.HTCLIENT) {
            _ = win32.SetCursor(win32.LoadCursorW(null, window.cursor));
            return 1;
        },
        win32.WM_DPICHANGED => {
            const r: *const win32.RECT = @ptrFromInt(@as(usize, @bitCast(lparam)));
            _ = win32.SetWindowPos(hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top, .{ .NOZORDER = 1, .NOACTIVATE = 1 });
            check(current.table.rescale(window.ui, @as(u16, @truncate(wparam)))) catch |err| {
                window.failure = err;
            };
            redraw(hwnd);
            return 0;
        },
        win32.WM_LBUTTONDOWN, win32.WM_MBUTTONDOWN, win32.WM_RBUTTONDOWN => _ = win32.SetCapture(hwnd),
        win32.WM_LBUTTONUP, win32.WM_MBUTTONUP, win32.WM_RBUTTONUP, win32.WM_KILLFOCUS => _ = win32.ReleaseCapture(),
        win32.WM_ACTIVATE => if (wparam & 0xffff != win32.WA_INACTIVE) {
            current.table.activated(window.ui);
            redraw(hwnd);
        },
        // Alt with a letter opens the window's own menus, not the system's,
        // which would beep; Alt+Space still opens the system menu
        win32.WM_SYSCHAR => if (wparam != ' ') return 0,
        win32.WM_MOUSEMOVE => trackLeave(hwnd),
        else => {},
    }
    switch (current.table.message(window.ui, hwnd, message, wparam, lparam)) {
        .passed => return win32.DefWindowProcW(hwnd, message, wparam, lparam),
        .held => return 0,
        .taken => {},
        .out_of_memory => {
            window.failure = error.OutOfMemory;
            _ = win32.DestroyWindow(hwnd);
            return 0;
        },
    }
    redraw(hwnd);
    // Alt and F10 stay the window's, but Alt+F4 and the other keys with Alt go to the system
    if (message == win32.WM_SYSKEYDOWN or message == win32.WM_SYSKEYUP) {
        const menu = @backingInt(win32.VK_MENU);
        if (wparam != menu and (wparam < @backingInt(win32.VK_F1) or @backingInt(win32.VK_F24) < wparam or wparam == @backingInt(win32.VK_F4)))
            return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    }
    if (message == win32.WM_SETFOCUS or message == win32.WM_KILLFOCUS) return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    return 0;
}

/// Builds, draws and presents a frame; asks for another while something moves.
fn frame(hwnd: win32.HWND) !void {
    var ps: win32.PAINTSTRUCT = undefined;
    _ = win32.BeginPaint(hwnd, &ps) orelse return;
    const w = &window;
    // the swap chain's present waits for the display; GDI's does not
    var flush = true;
    defer {
        _ = win32.EndPaint(hwnd, &ps);
        if (flush) _ = win32.DwmFlush();
    }
    // not the painting one, which draws only where Windows marked
    const hdc = win32.GetDC(hwnd) orelse return;
    defer _ = win32.ReleaseDC(hwnd, hdc);
    var client: win32.RECT = undefined;
    _ = win32.GetClientRect(hwnd, &client);
    const width: u32 = @intCast(@max(client.right, 0));
    const height: u32 = @intCast(@max(client.bottom, 0));
    if (width == 0 or height == 0) return;

    try build(hwnd, hdc, width, height);

    _ = w.frame_arena.reset(.retain_capacity);
    const arena = w.frame_arena.allocator();
    var bucket: *const rgl.drawlist.Bucket = &.empty;
    // what Windows asks to have painted again
    const asked: rgl.rect.PixelBox = .{
        .x0 = @intCast(std.math.clamp(ps.rcPaint.left, 0, client.right)),
        .y0 = @intCast(std.math.clamp(ps.rcPaint.top, 0, client.bottom)),
        .x1 = @intCast(std.math.clamp(ps.rcPaint.right, 0, client.right)),
        .y1 = @intCast(std.math.clamp(ps.rcPaint.bottom, 0, client.bottom)),
    };
    const any_asked = asked.x0 < asked.x1 and asked.y0 < asked.y1;
    if (w.gpu) |*g| {
        try check(current.table.draw(w.ui, .gpu, &bucket));
        if (g.frame(w.gpa, arena, &w.damage, bucket, width, height, any_asked)) |_| {
            flush = false;
            g.writeShown(w.gpa) catch |err| status("The frame was not captured ({s})", err);
        } else |err| switch (err) {
            error.OutOfMemory => return err,
            // drawn again on the software surface, with its own settings
            else => closeGpu(err),
        }
    }
    if (w.gpu == null) {
        if (w.surface.width != width or w.surface.height != height or w.bgra.len == 0) {
            const resized: rgl.Surface = try .init(w.gpa, width, height, .{ .sw = .{} });
            w.surface.deinit(w.gpa);
            w.surface = resized;
            w.bgra = try w.gpa.realloc(w.bgra, @as(usize, width) * height * 4);
        }
        try check(current.table.draw(w.ui, .software, &bucket));
        const drawn = try w.damage.submit(w.gpa, arena, &w.surface, bucket, .blank);
        // what changed, and what Windows asks for
        var part = drawn orelse asked;
        if (any_asked) part = part.unite(asked);
        try present.drawPart(hdc, 0, 0, &w.surface.impl.sw.target, w.bgra, part);
    }

    var next: line.Next = .{};
    current.table.next(w.ui, &next);
    if (next.cursor) |c| if (c != w.cursor) {
        w.cursor = c;
        _ = win32.SetCursor(win32.LoadCursorW(null, c));
    };
    if (next.again) redraw(hwnd);
    // the same timer again, if it still runs
    if (next.redraw_in_us) |us| _ = win32.SetTimer(hwnd, redraw_timer, @intCast(std.math.clamp(us / 1000, 1, std.math.maxInt(u32))), null);
}

/// Builds a frame, which takes in the events since the last one.
fn build(hwnd: win32.HWND, hdc: win32.HDC, width: u32, height: u32) !void {
    const hz = win32.GetDeviceCaps(hdc, win32.VREFRESH);
    var out: line.FrameOut = .{};
    try check(current.table.frame(window.ui, &.{ .hwnd = hwnd, .width = width, .height = height, .hz = @intCast(@max(hz, 0)), .dpi = win32.GetDpiForWindow(hwnd) }, &out));
    // asked outside of painting
    if (out.ask_close) _ = win32.PostMessageW(hwnd, ask_close, 0, 0);
    if (out.exit) _ = win32.PostMessageW(hwnd, win32.WM_CLOSE, 0, 0);
}

/// Takes in what was typed since the last frame, before the window closes:
/// a key becomes a command in one frame, which runs in the next.
fn takeIn(hwnd: win32.HWND) !void {
    const hdc = win32.GetDC(hwnd) orelse return;
    defer _ = win32.ReleaseDC(hwnd, hdc);
    var r: win32.RECT = undefined;
    _ = win32.GetClientRect(hwnd, &r);
    // a minimized window has no size, and its views would scroll for it
    var placement = std.mem.zeroInit(win32.WINDOWPLACEMENT, .{ .length = @sizeOf(win32.WINDOWPLACEMENT) });
    if (win32.IsIconic(hwnd) != 0 and win32.GetWindowPlacement(hwnd, &placement) != 0) r = placement.rcNormalPosition;
    const width: u32 = @intCast(@max(r.right - r.left, 0));
    const height: u32 = @intCast(@max(r.bottom - r.top, 0));
    if (width == 0 or height == 0) return;
    for (0..4) |_| {
        try build(hwnd, hdc, width, height);
        var next: line.Next = .{};
        current.table.next(window.ui, &next);
        if (!next.again) return;
    }
}

/// Draws the frames on the GPU when it can; the status bar says why not
/// when the setting asked for it.
fn openGpu(instance: ?win32.HINSTANCE, renderer: line.Renderer) void {
    window.gpu = GpuFrame.open(window.gpa, instance orelse return, window.hwnd) catch |err| {
        if (renderer == .vulkan) status("Vulkan could not be used ({s}); the frames are drawn in software", err);
        return;
    };
}

/// Goes back to the software surface after `err` on the GPU, drawing the
/// next frame whole.
fn closeGpu(err: anyerror) void {
    if (window.gpu) |*g| g.close(window.gpa);
    window.gpu = null;
    window.damage.invalidate();
    status("Vulkan failed ({s}); the frames are drawn in software", err);
}

fn capture(n: usize) !void {
    const prefix = window.capture orelse return;
    const g = if (window.gpu) |*g| g else return error.NoGpu;
    try g.capture(window.gpa, window.io, prefix, n);
    // the next frame presents the image asked for
    redraw(window.hwnd);
}

fn status(comptime fmt: []const u8, err: anyerror) void {
    var buf: [160]u8 = undefined;
    const text: []const u8 = std.fmt.bufPrint(&buf, fmt, .{@errorName(err)}) catch fmt;
    current.table.status(window.ui, &text);
}

/// Whether the window may close: nothing has changes not saved, or the
/// user saved them all or gave them up.
fn settled(hwnd: win32.HWND) !bool {
    var text: ?[:0]const u16 = null;
    try check(current.table.ask(window.ui, .window, &text));
    const given = ask(hwnd, text orelse return true);
    var done = false;
    try check(current.table.answer(window.ui, .window, given, &done));
    // the status bar says why
    if (given == .save and !done) redraw(hwnd);
    return done;
}

/// Asks whether to save what only the tabs of the last `ask_close` show
/// before they close.
fn askClose(hwnd: win32.HWND) !void {
    var text: ?[:0]const u16 = null;
    try check(current.table.ask(window.ui, .tabs, &text));
    var done = false;
    try check(current.table.answer(window.ui, .tabs, ask(hwnd, text orelse return), &done));
    redraw(hwnd);
}

/// Asks `question`, with Yes, No and Cancel.
fn ask(hwnd: win32.HWND, question: [:0]const u16) line.Answer {
    var style = win32.MB_YESNOCANCEL;
    style.ICONQUESTION = 1;
    return switch (win32.MessageBoxW(hwnd, question, L("RIPTIDE"), style)) {
        win32.IDYES => .save,
        win32.IDNO => .discard,
        else => .cancel,
    };
}

/// Asks for a frame from another thread, which has something for it.
fn wake(_: ?*anyopaque) void {
    _ = win32.PostMessageW(window.hwnd, wake_message, 0, 0);
}

/// Asks for a frame: a `WM_PAINT` with nothing marked to paint again, as
/// the frame presents what it changed and whatever Windows marks.
fn redraw(hwnd: win32.HWND) void {
    _ = win32.RedrawWindow(hwnd, null, null, win32.RDW_INTERNALPAINT);
}

/// Asks for `WM_MOUSELEAVE` while the real cursor is over the window; a
/// posted move elsewhere would end it at once.
fn trackLeave(hwnd: win32.HWND) void {
    var p: win32.POINT = undefined;
    if (win32.GetCursorPos(&p) == 0 or win32.WindowFromPoint(p) != hwnd) return;
    var tme: win32.TRACKMOUSEEVENT = .{ .cbSize = @sizeOf(win32.TRACKMOUSEEVENT), .dwFlags = win32.TME_LEAVE, .hwndTrack = hwnd, .dwHoverTime = 0 };
    _ = win32.TrackMouseEvent(&tme);
}
