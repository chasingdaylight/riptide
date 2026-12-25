//! `riptide ui`: a window whose whole client area the interface draws on,
//! through Vulkan where it can (`gpu_frame.zig`, #494) and on rgl's
//! software surface elsewhere; it shows the IDE's window frame (`src/ide`).
//! Frames run in `WM_PAINT`, for input, a resize or an animation, and draw
//! and present only what changed; between them the loop sleeps in
//! `GetMessageW`.
//!
//! The message handling follows `w32_wm_wnd_proc`
//! (`src/win32/window_manager/win32_window_manager.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");

const Design = @import("../designer/Design.zig");
const ide = @import("../ide/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Surfaces = @import("surfaces.zig");
const debug_engine = @import("debug_engine.zig");
const package_fetch = @import("package_fetch.zig");
const agent_pipe = @import("agent_pipe.zig");
const agent_socket = @import("agent_socket.zig");
const preview = @import("preview.zig");
const process_group = @import("process_group.zig");
const ui_events = @import("ui_events.zig");
const GpuFrame = @import("gpu_frame.zig");

const core = ui.core;
const font = rstd.rgl.font.cache;
const clipboard = rstd.windows.clipboard;
const clipboard_image = rstd.windows.clipboard_image;
const present = rstd.windows.present;
const rgl = rstd.rgl;
const win32 = rstd.win32.everything;
const Allocator = std.mem.Allocator;
const L = win32.L;

const class = L("RiptideUi");
/// Asks whether to save what tabs show before they close (`Window.closing`).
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

/// The software surface blurs what is under floating boxes as the
/// reference does (#278), but too slowly in a Debug build (a palette's
/// blur takes about 80 ms there, 8 in a fast build): there floating
/// backgrounds are made opaque instead (the reference's
/// `opaque_backgrounds` setting) to stay legible. The GPU blurs always.
const software_paint: ui.paint.Settings = if (sysinfo.mode == .debug)
    .{ .background_blur = false, .opaque_backgrounds = true }
else
    .{};

const Window = struct {
    gpa: Allocator,
    hwnd: win32.HWND,
    state: core.State,
    input: ui.Input,
    ide_frame: *ide.Frame,
    frame_arena: std.heap.ArenaAllocator,
    /// As large as the client area at the last frame.
    surface: rgl.Surface,
    /// The surface's pixels blue first, for GDI.
    bgra: []u8 = &.{},
    /// What of the surface the last frame drew, so that the next draws only what changed.
    damage: rgl.drawlist.Damage = .empty,
    cursor: core.wm.Cursor = .pointer,
    qpc_per_s: u64,
    /// The forms' design surfaces, once the window is made
    surfaces: ?Surfaces = null,
    /// The frames on the GPU, while it draws them.
    gpu: ?GpuFrame = null,
    /// Where `capture_message` writes.
    capture: ?[]const u8 = null,
    /// The close `ask_close` asks about.
    closing: ?ide.unsaved.Closing = null,
    failure: ?anyerror = null,
    /// The first half of a character of two UTF-16 units, whose messages
    /// come one after another.
    high_surrogate: ?u16 = null,
    /// What each key typed when it was pressed, by virtual-key code, for
    /// its release.
    typed: [256]u16 = @splat(0),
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
pub fn run(gpa: Allocator, io: std.Io, out: *std.Io.Writer, user_path: ?[]const u8, project: ?[]const u8, open: ?[]const u8, rdis_dir: ?[]const u8, local_dir: ?[]const u8, profiles: []const ide.terminal.Profiles.Profile, environ: *const std.process.Environ.Map, nt_symbol_path: ?[]const u8) !u8 {
    var cache: font.Cache = .init(gpa);
    defer cache.deinit();
    // after the fallback fonts the frame opens (`ide.fallback_fonts`)
    cache.useSystemFallback(io) catch {};
    var user_arena: std.heap.ArenaAllocator = .init(gpa);
    defer user_arena.deinit();
    const user = if (user_path) |p| try ide.user_file.load(user_arena.allocator(), io, p) else null;
    var named = if (user) |text| try ide.font_settings.read(gpa, text) else ide.font_settings.Settings{ .gpa = gpa };
    defer named.deinit();
    const opened = named.open(&cache, io, .{ ide.Frame.main_font_path, ide.Frame.code_font_path }) catch |err| switch (err) {
        error.FontNotFound => {
            try out.print("riptide: a font is missing; the window needs Segoe UI ({s}) and Consolas ({s})\n", .{ ide.Frame.main_font_path, ide.Frame.code_font_path });
            return 1;
        },
        else => return err,
    };
    if (opened.failed) |p| try out.print("riptide: the font {s} could not be read; the default is used\n", .{p});
    // closed after the frame, whose engine ends what is in it first
    const debug_job: ?rstd.windows.job.Job = rstd.windows.job.Job.create() catch null;
    defer if (debug_job) |j| j.close();
    var frame_ui: ide.Frame = undefined;
    const icon_font = try ui.icons.open(&cache);
    const faces = try ide.font_settings.faces(user_arena.allocator(), &cache, io, opened.main);
    try frame_ui.init(gpa, .{ .main = opened.main, .code = opened.code, .icons = icon_font, .strong = faces.strong, .emphasis = faces.emphasis, .strong_emphasis = faces.strong_emphasis }, user);
    defer frame_ui.deinit();
    frame_ui.io = io;
    frame_ui.user_path = user_path;
    try frame_ui.symbols.fromEnvironment(nt_symbol_path);
    // the theme file the user's theme names, which needs the two above
    try frame_ui.applyTheme();
    frame_ui.projects.process_options.wake = .{ .func = wake };
    frame_ui.projects.process_options.group = process_group.group;
    const pty_base: ide.terminal.shell_pty.Base = .{ .io = io, .environ = environ };
    frame_ui.terminals.starter = ide.terminal.shell_pty.starter(&pty_base);
    frame_ui.terminals.wake = .{ .func = wake };
    frame_ui.terminals.profiles.found = profiles;
    // the agents of the Agent Client Protocol on `PATH`, for the Agent tabs
    frame_ui.acp.profiles.found = try ide.agents.acp.Profiles.detectAll(user_arena.allocator(), environ, .onDisk(&io));
    // RIPTIDE's MCP server, its endpoint made with the first agent's tab
    const pipe_base: agent_pipe.Base = .{ .io = io };
    frame_ui.mcp.starter = agent_pipe.starter(&pipe_base);
    frame_ui.mcp.wake = .{ .func = wake };
    frame_ui.mcp.pid = win32.GetCurrentProcessId();
    frame_ui.mcp.exe = std.process.executablePathAlloc(io, user_arena.allocator()) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => "",
    };
    // Claude Code's `ide` server, made with the first Claude Code tab (#464)
    const socket_base: agent_socket.Base = .{ .io = io };
    frame_ui.claude_ide.core.starter = agent_socket.starter(&socket_base);
    frame_ui.claude_ide.core.wake = .{ .func = wake };
    frame_ui.claude_ide.core.pid = frame_ui.mcp.pid;
    frame_ui.claude_ide.config_dir = try ide.agents.ClaudeIde.folderOf(user_arena.allocator(), environ);
    frame_ui.claude_ide.running = rstd.windows.process.isRunning;
    // INFINITE: the caret does not blink
    const blink = win32.GetCaretBlinkTime();
    frame_ui.terminals.blink_ms = if (blink == std.math.maxInt(u32)) 0 else blink;
    frame_ui.shell = .{ .recycle = rstd.windows.shell.recycle, .open = rstd.windows.shell.openWithDefault, .reveal = rstd.windows.shell.showInExplorer };
    frame_ui.packages.local = local_dir;
    // the servers the release archive carries beside the program (#402)
    if (std.process.executableDirPathAlloc(io, user_arena.allocator())) |dir| {
        frame_ui.packages.carried = try std.Io.Dir.path.join(user_arena.allocator(), &.{ dir, "packages" });
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {},
    }
    frame_ui.packages.fetcher = package_fetch.fetcher;
    frame_ui.packages.wake = .{ .func = wake };
    if (project) |folder| try ide.project_commands.openProject(&frame_ui, folder);
    if (open) |path| try frame_ui.openFile(path);
    var qpc_per_s: win32.LARGE_INTEGER = undefined;
    _ = win32.QueryPerformanceFrequency(&qpc_per_s);
    window = .{
        .gpa = gpa,
        .hwnd = undefined,
        .state = .init(gpa, &cache),
        .input = .init(gpa),
        .ide_frame = &frame_ui,
        .frame_arena = .init(gpa),
        .surface = try .init(gpa, 1, 1, .{ .sw = .{} }),
        .qpc_per_s = @intCast(qpc_per_s.QuadPart),
        .capture = environ.get("RIPTIDE_CAPTURE"),
    };
    defer {
        if (window.gpu) |*g| g.close(gpa);
        window.surface.deinit(gpa);
        window.damage.deinit(gpa);
        gpa.free(window.bgra);
        window.frame_arena.deinit();
        window.input.deinit();
        window.state.deinit();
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
    window.surfaces = .init(gpa, instance, window.hwnd);
    if (frame_ui.renderer != .software) openGpu(instance, frame_ui.renderer);
    frame_ui.designs.on_release = forgetDesign;
    // once the window is there for its threads to wake
    try debug_engine.start(gpa, user_arena.allocator(), io, &frame_ui, debug_job, rdis_dir, wake);
    _ = win32.ShowWindow(window.hwnd, win32.SW_SHOWDEFAULT);

    var msg: win32.MSG = undefined;
    while (win32.GetMessageW(&msg, null, 0, 0) > 0) {
        if (preview.dialogMessage(&msg)) continue;
        _ = win32.TranslateMessage(&msg);
        _ = win32.DispatchMessageW(&msg);
    }
    if (user_path) |p| {
        // the lists as they are now, in case the file was edited
        _ = try frame_ui.rereadUserFile();
        const text = try frame_ui.userText(gpa);
        defer gpa.free(text);
        ide.user_file.save(io, p, text) catch |err| try out.print("riptide: the settings were not saved to {s}: {s}\n", .{ p, @errorName(err) });
    }
    if (window.failure) |err| return err;
    return @intCast(msg.wParam & 0xff);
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
        win32.WM_TIMER => if (wparam == redraw_timer) {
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
            if (!ide.exit_question.mayClose(window.ide_frame)) {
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
            // the surfaces go before the designs they show
            if (window.surfaces) |*s| s.deinit();
            window.surfaces = null;
            win32.PostQuitMessage(0);
            return 0;
        },
        // the surfaces set their own
        win32.WM_SETCURSOR => if (wparam == @intFromPtr(hwnd) and lparam & 0xffff == win32.HTCLIENT) {
            _ = win32.SetCursor(win32.LoadCursorW(null, cursorName(window.cursor)));
            return 1;
        },
        win32.WM_DPICHANGED => {
            const r: *const win32.RECT = @ptrFromInt(@as(usize, @bitCast(lparam)));
            _ = win32.SetWindowPos(hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top, .{ .NOZORDER = 1, .NOACTIVATE = 1 });
            if (window.surfaces) |*s| s.rescale(@as(u16, @truncate(wparam))) catch |err| {
                window.failure = err;
            };
            redraw(hwnd);
            return 0;
        },
        win32.WM_LBUTTONDOWN, win32.WM_MBUTTONDOWN, win32.WM_RBUTTONDOWN => _ = win32.SetCapture(hwnd),
        win32.WM_LBUTTONUP, win32.WM_MBUTTONUP, win32.WM_RBUTTONUP, win32.WM_KILLFOCUS => _ = win32.ReleaseCapture(),
        // files written meanwhile by other programs show in the Files view
        // and in the text tabs
        win32.WM_ACTIVATE => if (wparam & 0xffff != win32.WA_INACTIVE) {
            window.ide_frame.projects.markStale();
            window.ide_frame.documents.stale = true;
            redraw(hwnd);
        },
        // Alt with a letter opens the window's own menus, not the system's,
        // which would beep; Alt+Space still opens the system menu
        win32.WM_SYSCHAR => if (wparam != ' ') return 0,
        win32.WM_MOUSEMOVE => trackLeave(hwnd),
        win32.WM_MOUSELEAVE => {
            push(.{ .kind = .mouse_move, .pos = ui.Input.nowhere });
            redraw(hwnd);
            return 0;
        },
        else => {},
    }
    var char = wparam;
    if (message == win32.WM_CHAR) {
        const unit: u16 = @truncate(wparam);
        const high = window.high_surrogate;
        window.high_surrogate = if (std.unicode.utf16IsHighSurrogate(unit)) unit else null;
        if (window.high_surrogate != null) return 0;
        if (high) |h| char = std.unicode.utf16DecodeSurrogatePair(&.{ h, unit }) catch wparam;
    }
    var text: [4]u8 = undefined;
    const t = ui_events.translate(message, char, lparam, modifiers(), clientOrigin(hwnd), &text) orelse
        return win32.DefWindowProcW(hwnd, message, wparam, lparam);
    switch (t) {
        .event => |ev| {
            var e = ev;
            if (e.native) |*n| nativeState(hwnd, n, e.kind == .press);
            push(e);
        },
        .focus => |f| window.input.setFocused(f),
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

    // the events become commands, which run with those asked for last frame
    const events_arena = w.input.events_arena.allocator();
    try w.ide_frame.beginFrame(&w.input.events, events_arena);
    if (w.ide_frame.close_asked) |closing| {
        w.closing = closing;
        _ = win32.PostMessageW(hwnd, ask_close, 0, 0);
        w.ide_frame.close_asked = null;
    }
    const hz = win32.GetDeviceCaps(hdc, win32.VREFRESH);
    const dt: f32 = 1 / @as(f32, @floatFromInt(if (hz > 1) hz else 60));
    try w.state.beginBuild(w.input.frame(.{
        .window = @fromBackingInt(@intFromPtr(hwnd)),
        .client_rect = .{ .max = .{ .x = @floatFromInt(width), .y = @floatFromInt(height) } },
        .now_us = nowUs(),
        .dt = dt,
        .modifiers = modifiers(),
        .double_click_time = @as(f32, @floatFromInt(win32.GetDoubleClickTime())) / 1000,
        .theme = w.ide_frame.theme,
        .animation_info = ui.Input.animationInfo(dt),
        .icon_info = if (w.ide_frame.fonts.icons) |t| ui.icons.info(t) else .{},
        .clipboard_text = try pastedText(events_arena),
    }));
    w.ide_frame.clipboard_has_text = clipboard.hasText();
    w.ide_frame.clipboard_has_image = clipboard_image.hasImage();
    w.ide_frame.clipboard_image = clipboardImage;
    try w.ide_frame.build(&w.state, @floatFromInt(win32.GetDpiForWindow(hwnd)));
    try w.state.endBuild();
    if (w.ide_frame.exit_requested) {
        // asked outside of painting
        w.ide_frame.exit_requested = false;
        _ = win32.PostMessageW(hwnd, win32.WM_CLOSE, 0, 0);
    }
    if (w.surfaces) |*s| try s.place(w.ide_frame, &w.state);
    w.input.endFrame();
    if (w.state.output.clipboard_text) |text| clipboard.setText(w.gpa, hwnd, text) catch |err| switch (err) {
        error.OutOfMemory => return err,
        // a clipboard another program holds, or bad text, copies nothing
        else => {},
    };

    _ = w.frame_arena.reset(.retain_capacity);
    const arena = w.frame_arena.allocator();
    var bucket: rgl.drawlist.Bucket = .empty;
    // what Windows asks to have painted again
    const asked: rgl.rect.PixelBox = .{
        .x0 = @intCast(std.math.clamp(ps.rcPaint.left, 0, client.right)),
        .y0 = @intCast(std.math.clamp(ps.rcPaint.top, 0, client.bottom)),
        .x1 = @intCast(std.math.clamp(ps.rcPaint.right, 0, client.right)),
        .y1 = @intCast(std.math.clamp(ps.rcPaint.bottom, 0, client.bottom)),
    };
    const any_asked = asked.x0 < asked.x1 and asked.y0 < asked.y1;
    if (w.gpu) |*g| {
        try ui.paint.drawUi(&w.state, arena, &bucket, .{});
        if (g.frame(w.gpa, arena, &w.damage, &bucket, width, height, any_asked)) |_| {
            flush = false;
            g.writeShown(w.gpa) catch |err| status("The frame was not captured ({s})", err);
        } else |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                closeGpu(err);
                // drawn again on the software surface, with its own settings
                bucket = .empty;
            },
        }
    }
    if (w.gpu == null) {
        if (w.surface.width != width or w.surface.height != height or w.bgra.len == 0) {
            const resized: rgl.Surface = try .init(w.gpa, width, height, .{ .sw = .{} });
            w.surface.deinit(w.gpa);
            w.surface = resized;
            w.bgra = try w.gpa.realloc(w.bgra, @as(usize, width) * height * 4);
        }
        try ui.paint.drawUi(&w.state, arena, &bucket, software_paint);
        const drawn = try w.damage.submit(w.gpa, arena, &w.surface, &bucket, .blank);
        // what changed, and what Windows asks for
        var part = drawn orelse asked;
        if (any_asked) part = part.unite(asked);
        try present.drawPart(hdc, 0, 0, &w.surface.impl.sw.target, w.bgra, part);
    }

    if (w.state.output.cursor) |c| if (c != w.cursor) {
        w.cursor = c;
        _ = win32.SetCursor(win32.LoadCursorW(null, cursorName(c)));
    };
    if (w.state.animating() or w.ide_frame.queue.pending()) redraw(hwnd);
    // the same timer again, if it still runs
    if (w.ide_frame.redraw_in_us) |us| _ = win32.SetTimer(hwnd, redraw_timer, @intCast(std.math.clamp(us / 1000, 1, std.math.maxInt(u32))), null);
}

/// Draws the frames on the GPU when it can; the status bar says why not
/// when the setting asked for it.
fn openGpu(instance: ?win32.HINSTANCE, renderer: ide.Frame.renderer_setting.Renderer) void {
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
    const io = window.ide_frame.io orelse return;
    const g = if (window.gpu) |*g| g else return error.NoGpu;
    try g.capture(window.gpa, io, prefix, n);
    // the next frame presents the image asked for
    redraw(window.hwnd);
}

fn status(comptime fmt: []const u8, err: anyerror) void {
    var buf: [160]u8 = undefined;
    window.ide_frame.setStatus(std.fmt.bufPrint(&buf, fmt, .{@errorName(err)}) catch fmt);
}

/// Whether the window may close: nothing has changes not saved, or the
/// user saved them all or gave them up.
fn settled(hwnd: win32.HWND) !bool {
    var arena_state: std.heap.ArenaAllocator = .init(window.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const question = try ide.unsaved.question(window.ide_frame, arena) orelse return true;
    switch (try ask(hwnd, arena, question) orelse return false) {
        .save => {
            if (try ide.unsaved.saveAll(window.ide_frame, arena)) return true;
            // the status bar says why
            redraw(hwnd);
            return false;
        },
        .discard => return true,
    }
}

/// Asks whether to save what only the tabs of `window.closing` show before
/// they close.
fn askClose(hwnd: win32.HWND) !void {
    const closing = window.closing orelse return;
    window.closing = null;
    var arena_state: std.heap.ArenaAllocator = .init(window.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const question = try ide.unsaved.closeQuestion(window.ide_frame, closing, arena) orelse return;
    try ide.unsaved.answerClose(window.ide_frame, closing, try ask(hwnd, arena, question));
    redraw(hwnd);
}

/// Asks `question`, with Yes, No and Cancel; null for Cancel.
fn ask(hwnd: win32.HWND, arena: Allocator, question: []const u8) Allocator.Error!?ide.unsaved.Answer {
    const text: [:0]const u16 = std.unicode.utf8ToUtf16LeAllocZ(arena, question) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidUtf8 => L("Save the changes?"),
    };
    var style = win32.MB_YESNOCANCEL;
    style.ICONQUESTION = 1;
    return switch (win32.MessageBoxW(hwnd, text, L("RIPTIDE"), style)) {
        win32.IDYES => .save,
        win32.IDNO => .discard,
        else => null,
    };
}

/// Asks for a frame from another thread, which has something for it.
fn wake(_: ?*anyopaque) void {
    _ = win32.PostMessageW(window.hwnd, wake_message, 0, 0);
}

/// Lets go of the surface of a form that goes.
fn forgetDesign(d: *Design) void {
    if (window.surfaces) |*s| s.forget(d);
}

/// The clipboard's text when an event pastes, in `arena`; none when it
/// cannot be had.
fn pastedText(arena: Allocator) Allocator.Error!?[]const u8 {
    for (window.input.events.nodes.items) |n| if (n.v.flags & core.event_flag.paste != 0) {
        return clipboard.getText(arena, window.hwnd) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => null,
        };
    };
    return null;
}

/// The clipboard's image as a PNG file, in `gpa`; none when it cannot be
/// had.
fn clipboardImage(gpa: Allocator) Allocator.Error!?[]u8 {
    return clipboard_image.getPng(gpa, window.hwnd) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

fn push(ev: core.Event) void {
    var e = ev;
    e.timestamp_us = nowUs();
    window.input.push(e) catch |err| {
        window.failure = err;
        _ = win32.DestroyWindow(window.hwnd);
    };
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

fn modifiers() core.wm.Modifiers {
    const m = core.wm.modifier;
    var out: core.wm.Modifiers = 0;
    if (win32.GetKeyState(@backingInt(win32.VK_CONTROL)) < 0) out |= m.ctrl;
    if (win32.GetKeyState(@backingInt(win32.VK_SHIFT)) < 0) out |= m.shift;
    if (win32.GetKeyState(@backingInt(win32.VK_MENU)) < 0) out |= m.alt;
    // and those pressed through messages, which Windows does not count when posted
    return out | window.input.modifiers;
}

/// What a key's message does not say: the character it types, whose message
/// is the next one in the queue (`TranslateMessage`), and the modifiers'
/// sides and locks.
fn nativeState(hwnd: win32.HWND, n: *core.wm.NativeKey, press: bool) void {
    if (press) {
        var next: win32.MSG = undefined;
        const has = win32.PeekMessageW(&next, hwnd, win32.WM_KEYFIRST, win32.WM_KEYLAST, win32.PM_NOREMOVE) != 0;
        window.typed[n.code] = if (has and (next.message == win32.WM_CHAR or next.message == win32.WM_SYSCHAR)) @truncate(next.wParam) else 0;
    }
    n.char = window.typed[n.code];
    n.right_ctrl = win32.GetKeyState(@backingInt(win32.VK_RCONTROL)) < 0;
    n.right_alt = win32.GetKeyState(@backingInt(win32.VK_RMENU)) < 0;
    n.caps_lock = win32.GetKeyState(@backingInt(win32.VK_CAPITAL)) & 1 != 0;
    n.num_lock = win32.GetKeyState(@backingInt(win32.VK_NUMLOCK)) & 1 != 0;
}

fn clientOrigin(hwnd: win32.HWND) core.PointF32 {
    var p: win32.POINT = .{ .x = 0, .y = 0 };
    _ = win32.ClientToScreen(hwnd, &p);
    return .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y) };
}

fn nowUs() u64 {
    var t: win32.LARGE_INTEGER = undefined;
    _ = win32.QueryPerformanceCounter(&t);
    const ticks: u64 = @intCast(t.QuadPart);
    return ticks / window.qpc_per_s * std.time.us_per_s + ticks % window.qpc_per_s * std.time.us_per_s / window.qpc_per_s;
}

fn cursorName(c: core.wm.Cursor) [*:0]align(1) const u16 {
    return switch (c) {
        .pointer => win32.IDC_ARROW,
        .i_bar => win32.IDC_IBEAM,
        .left_right => win32.IDC_SIZEWE,
        .up_down => win32.IDC_SIZENS,
        .down_right => win32.IDC_SIZENWSE,
        .up_right => win32.IDC_SIZENESW,
        .up_down_left_right => win32.IDC_SIZEALL,
        .hand_point => win32.IDC_HAND,
        .disabled => win32.IDC_NO,
    };
}
