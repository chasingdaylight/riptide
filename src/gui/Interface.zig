//! The interface's side of the line (`table.zig`): the IDE's frame, the
//! boxes it is built of and the events between two frames, with what of
//! Windows they are given (the clipboard, the shell, the design surfaces).
//! The window reaches it through `table` alone.

const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");

const Design = @import("../designer/Design.zig");
const ide = @import("../ide/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Saver = @import("../saving/Saver.zig");
const Surfaces = @import("surfaces.zig");
const controls = @import("controls.zig");
const current = @import("current.zig");
const line = @import("table.zig");
const marks = @import("marks.zig");
const package_fetch = @import("package_fetch.zig");
const own_io = @import("own_io.zig");
const page_color = @import("page_color.zig");
const placement = @import("placement.zig");
const preview = @import("preview.zig");
const surface = @import("surface.zig");
const messages = @import("ui_messages.zig");

const core = ui.core;
const clipboard = rstd.windows.clipboard;
const clipboard_image = rstd.windows.clipboard_image;
const rgl = rstd.rgl;
const win32 = rstd.win32.everything;
const Allocator = std.mem.Allocator;
const Handle = line.Handle;
const Result = line.Result;
const L = win32.L;

const Interface = @This();

/// The software surface blurs what is under floating boxes as the
/// reference does (#278), but too slowly in a Debug build (a palette's
/// blur takes about 80 ms there, 8 in a fast build): there floating
/// backgrounds are made opaque instead (the reference's
/// `opaque_backgrounds` setting) to stay legible. The GPU blurs always.
const software_paint: ui.paint.Settings = if (sysinfo.mode == .debug)
    .{ .background_blur = false, .opaque_backgrounds = true }
else
    .{};

gpa: Allocator,
io: std.Io,
/// Where `io` is from in the split build.
ios: ?*own_io.Kept = null,
wake: @FieldType(line.Start, "wake"),
/// What lives as long as the interface.
arena: std.heap.ArenaAllocator,
fonts: ide.font_settings.Settings,
starters: *const line.Starters,
frame: ide.Frame,
state: core.State,
input: ui.Input,
keys: messages.Keys = .{},
frame_arena: std.heap.ArenaAllocator,
/// What the frame draws, in `frame_arena`.
bucket: rgl.drawlist.Bucket = .empty,
/// The window, while there is one.
hwnd: ?win32.HWND = null,
/// The forms' design surfaces, while there is a window.
surfaces: ?Surfaces = null,
procedures: *const line.Procedures,
/// The preview of a form, while one is shown.
shown: ?*preview.Open = null,
/// The close of tabs that `Question.tabs` is to ask about, and the one it
/// asked about, while its answer is waited for.
closing: ?ide.unsaved.Closing = null,
asking: ?ide.unsaved.Closing = null,
/// The text of the question asked last.
question_arena: std.heap.ArenaAllocator,
/// What `write` wrote.
written_arena: std.heap.ArenaAllocator,
/// Whether it was made from what the code before kept, its engine too.
taken: bool,
/// The name of the error behind the last `failed`.
error_name: []const u8 = "",

/// The one interface, for the functions it gives that are told of none.
var made_one: ?*Interface = null;
/// The window of the frame being built, for the clipboard.
var owner: ?win32.HWND = null;

pub const table: line.Table = .{
    .make = make,
    .adopt = adopt,
    .write = write,
    .letGo = letGo,
    .end = end,
    .failure = failure,
    .windowMade = windowMade,
    .windowGoing = windowGoing,
    .rescale = rescale,
    .activated = activated,
    .dialogMessage = dialogMessage,
    .message = message,
    .window = windowMessage,
    .control = controlMessage,
    .frame = takeFrame,
    .draw = draw,
    .next = next,
    .status = status,
    .mayClose = mayClose,
    .ask = ask,
    .answer = answer,
    .save = save,
};

fn of(handle: *Handle) *Interface {
    return @ptrCast(@alignCast(handle));
}

/// `err` as a result, its name kept for `failure`.
fn failed(self: *Interface, err: anyerror) Result {
    if (err == error.OutOfMemory) return .out_of_memory;
    self.error_name = @errorName(err);
    return .failed;
}

fn failure(handle: *Handle, name: *[]const u8) callconv(.c) void {
    name.* = of(handle).error_name;
}

fn make(start: *const line.Start, made: *line.Made) callconv(.c) Result {
    const self = start.gpa.create(Interface) catch return .out_of_memory;
    const before = made_one;
    self.init(start, made) catch |err| {
        made_one = before;
        start.gpa.destroy(self);
        if (err == error.OutOfMemory) return .out_of_memory;
        made.failure = @errorName(err);
        return .failed;
    };
    made.handle = @ptrCast(self);
    made.renderer = switch (self.frame.renderer) {
        .auto => .auto,
        .vulkan => .vulkan,
        .software => .software,
    };
    return .ok;
}

fn init(self: *Interface, start: *const line.Start, made: *line.Made) !void {
    const gpa = start.gpa;
    var ios: ?*own_io.Kept = null;
    const io = if (current.hot_reload) try own_io.make(gpa, &ios) else start.io;
    errdefer own_io.end(gpa, ios);
    self.* = .{
        .gpa = gpa,
        .io = io,
        .ios = ios,
        .wake = start.wake,
        .procedures = start.procedures,
        .arena = .init(gpa),
        .fonts = undefined,
        .starters = start.starters,
        .frame = undefined,
        .state = undefined,
        .input = undefined,
        .frame_arena = .init(gpa),
        .question_arena = .init(gpa),
        .written_arena = .init(gpa),
        .taken = start.before != null,
    };
    errdefer self.arena.deinit();
    const arena = self.arena.allocator();
    // where a file's new text is until it is written
    const saver: Saver = .{ .folder = if (start.local_dir) |dir| try std.Io.Dir.path.join(arena, &.{ dir, "saving" }) else null };
    if (start.before == null) if (start.user_path) |p| try saver.finish(gpa, io, p);
    const user = if (start.before) |b| b.settings() orelse return error.BadSaved else if (start.user_path) |p| try ide.user_file.load(arena, io, p) else null;
    self.fonts = if (user) |text| try ide.font_settings.read(gpa, text) else .{ .gpa = gpa };
    errdefer self.fonts.deinit();
    const opened = try self.fonts.open(arena, start.cache, io);
    made.bad_font = opened.failed;
    const icon_font = try ui.icons.open(start.cache);
    const faces = opened.faces;
    const fr = &self.frame;
    try fr.init(gpa, .{ .main = opened.main, .code = opened.code, .icons = icon_font, .strong = faces.strong, .emphasis = faces.emphasis, .strong_emphasis = faces.strong_emphasis }, user);
    errdefer fr.deinit();
    self.bind();
    fr.keepCopiesIn(saver.folder);
    fr.user_path = start.user_path;
    try fr.symbols.fromEnvironment(start.nt_symbol_path);
    // the theme file the user's theme names, which needs the two above
    if (start.before == null) try fr.applyTheme();
    fr.projects.process_options.wake = self.wake;
    fr.terminals.wake = self.wake;
    fr.terminals.profiles.found = start.profiles;
    // the agents of the Agent Client Protocol on `PATH`, for the Agent tabs
    fr.acp.profiles.found = try ide.agents.acp.Profiles.detectAll(arena, start.environ, .onDisk(&self.io));
    fr.mcp.wake = self.wake;
    fr.mcp.pid = win32.GetCurrentProcessId();
    fr.mcp.exe = std.process.executablePathAlloc(io, arena) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => "",
    };
    fr.claude_ide.core.wake = self.wake;
    fr.claude_ide.core.pid = fr.mcp.pid;
    fr.claude_ide.config_dir = try ide.agents.ClaudeIde.folderOf(arena, start.environ);
    // INFINITE: the caret does not blink
    const blink = win32.GetCaretBlinkTime();
    fr.terminals.blink_ms = if (blink == std.math.maxInt(u32)) 0 else blink;
    fr.packages.local = start.local_dir;
    // the servers the release archive carries beside the program (#402)
    if (std.process.executableDirPathAlloc(io, arena)) |dir| {
        fr.packages.carried = try std.Io.Dir.path.join(arena, &.{ dir, "packages" });
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {},
    }
    fr.packages.wake = .{ .ctx = self.wake.ctx, .func = self.wake.func };
    const sessions = try ide.Session.folderFor(arena, io, start.environ, start.user_path);
    fr.session.folder = sessions;
    if (start.before) |b| {
        errdefer ide.saved.running.letGo(fr);
        try ide.saved.whole.put(b, io, fr, &made.lost);
        ide.unfinished.goOn(fr);
        // the project's, which is there now
        try fr.applyTheme();
    } else {
        try ide.Session.begin(fr, sessions, start.project, start.open != null);
        if (start.open) |path| try fr.openFile(path);
        try ide.unfinished.open(fr);
    }
    made.place = fr.window_place;
    self.state = .init(gpa, start.cache);
    self.input = .init(gpa);
}

fn adopt(handle: *Handle) callconv(.c) Result {
    const self = of(handle);
    self.io = own_io.make(self.gpa, &self.ios) catch return .out_of_memory;
    self.bind();
    return .ok;
}

fn write(handle: *Handle, out: *line.Written) callconv(.c) Result {
    const self = of(handle);
    out.* = .{};
    if (self.closing != null or self.asking != null) {
        out.waits = "the question asked is answered";
        return .ok;
    }
    out.waits = ide.saved.settled.waitsUntil(&self.frame);
    if (out.waits != null) return .ok;
    _ = self.written_arena.reset(.free_all);
    out.whole = ide.saved.whole.write(self.written_arena.allocator(), &self.frame) catch |err| return self.failed(err);
    return .ok;
}

fn letGo(handle: *Handle) callconv(.c) void {
    const self = of(handle);
    ide.saved.running.letGo(&self.frame);
    if (self.shown) |p| preview.close(p);
}

/// Sets what is kept that points into the program (`ide.Frame.bind`), with
/// the functions of Windows' that the frame is given.
fn bind(self: *Interface) void {
    made_one = self;
    const fr = &self.frame;
    fr.bind(self.io);
    fr.designs.on_release = forgetDesign;
    fr.projects.process_options.runner = self.starters.process;
    fr.terminals.starter = self.starters.terminal;
    // RIPTIDE's MCP server, its endpoint made with the first agent's tab
    fr.mcp.starter = self.starters.agent_pipe;
    // Claude Code's `ide` server, made with the first Claude Code tab (#464)
    fr.claude_ide.core.starter = self.starters.agent_socket;
    fr.claude_ide.running = rstd.windows.process.isRunning;
    fr.shell = .{ .recycle = rstd.windows.shell.recycle, .open = rstd.windows.shell.openWithDefault, .reveal = rstd.windows.shell.showInExplorer };
    fr.packages.fetcher = package_fetch.fetcher;
}

fn end(handle: *Handle) callconv(.c) void {
    const self = of(handle);
    const gpa = self.gpa;
    // the next code's may be this program's own
    if (made_one == self) made_one = null;
    self.written_arena.deinit();
    self.question_arena.deinit();
    self.frame_arena.deinit();
    self.input.deinit();
    self.state.deinit();
    self.frame.deinit();
    self.fonts.deinit();
    self.arena.deinit();
    own_io.end(gpa, self.ios);
    gpa.destroy(self);
}

fn windowMade(handle: *Handle, hwnd: win32.HWND) callconv(.c) Result {
    const self = of(handle);
    self.hwnd = hwnd;
    self.surfaces = .init(self.gpa, win32.GetModuleHandleW(null), hwnd, self.procedures, &self.shown);
    if (self.taken) return .ok;
    const debugger = &self.frame.debugger;
    var got: line.Debugger = .{};
    const result = self.starters.engine(self.starters.ctx, &self.frame.symbols.value, &got);
    if (got.exe.len > 0) debugger.dap.own = .{ .exe = got.exe, .symbols_dir = got.symbols_dir };
    const why = switch (result) {
        .ok => {
            debugger.engine = got.engine;
            return .ok;
        },
        .out_of_memory => return .out_of_memory,
        .no_job => "no job could be made for its converters",
        .no_folder => "LOCALAPPDATA is not set",
        .no_path => "the program's path is not known",
        .no_threads => "its threads could not be started",
    };
    var buf: [120]u8 = undefined;
    self.frame.setStatus(std.mem.print(&buf, "The debugger is not there: {s}", .{why}) catch why);
    return .ok;
}

/// The surfaces go before the designs they show.
fn windowGoing(handle: *Handle) callconv(.c) void {
    const self = of(handle);
    self.takePlace();
    self.hwnd = null;
    if (self.surfaces) |*s| s.deinit();
    self.surfaces = null;
}

/// Notes where the window is, for the user's file.
fn takePlace(self: *Interface) void {
    if (placement.of(self.hwnd orelse return)) |p| self.frame.window_place = p;
}

/// Lets go of the surface of a form that goes.
fn forgetDesign(d: *Design) void {
    const self = made_one orelse return;
    if (self.surfaces) |*s| s.forget(d);
}

fn rescale(handle: *Handle, dpi: u32) callconv(.c) Result {
    const self = of(handle);
    if (self.surfaces) |*s| s.rescale(dpi) catch |err| return self.failed(err);
    return .ok;
}

/// Files written meanwhile by other programs show in the Files view and in
/// the text tabs.
fn activated(handle: *Handle) callconv(.c) void {
    const self = of(handle);
    self.frame.projects.markStale();
    self.frame.documents.stale = true;
    self.frame.sessions.stale = true;
}

fn dialogMessage(handle: *Handle, msg: *win32.MSG) callconv(.c) bool {
    return preview.dialogMessage(of(handle).shown orelse return false, msg);
}

fn windowMessage(kind: line.WindowKind, hwnd: win32.HWND, msg: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.c) win32.LRESULT {
    return switch (kind) {
        .surface => surface.surfaceMessage(hwnd, msg, wparam, lparam),
        .form => surface.clientMessage(hwnd, msg, wparam, lparam),
        .edge => marks.edgeMessage(hwnd, msg, wparam, lparam),
        .marks => marks.overlayMessage(hwnd, msg, wparam, lparam),
        .preview => preview.message(hwnd, msg, wparam, lparam),
    };
}

fn controlMessage(kind: line.ControlKind, hwnd: win32.HWND, msg: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, data: usize) callconv(.c) win32.LRESULT {
    return switch (kind) {
        .designed => controls.passThrough(hwnd, msg, wparam, lparam, data == 1),
        .page_box => page_color.filled(hwnd, msg, wparam, lparam),
    };
}

fn message(handle: *Handle, hwnd: win32.HWND, msg: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.c) line.Outcome {
    const self = of(handle);
    return self.keys.message(&self.input, hwnd, msg, wparam, lparam) catch .out_of_memory;
}

fn takeFrame(handle: *Handle, in: *const line.FrameIn, out: *line.FrameOut) callconv(.c) Result {
    const self = of(handle);
    self.buildFrame(in, out) catch |err| return self.failed(err);
    return .ok;
}

fn buildFrame(self: *Interface, in: *const line.FrameIn, out: *line.FrameOut) core.Error!void {
    const fr = &self.frame;
    owner = in.hwnd;
    // the events become commands, which run with those asked for last frame
    const events_arena = self.input.events_arena.allocator();
    try fr.beginFrame(&self.input.events, events_arena);
    if (fr.close_asked) |closing| {
        self.closing = closing;
        out.ask_close = true;
        fr.close_asked = null;
    }
    const dt: f32 = 1 / @as(f32, @floatFromInt(if (in.hz > 1) in.hz else 60));
    try self.state.beginBuild(self.input.frame(.{
        .window = @fromBackingInt(@intFromPtr(in.hwnd)),
        .client_rect = .{ .max = .{ .x = @floatFromInt(in.width), .y = @floatFromInt(in.height) } },
        .now_us = messages.nowUs(),
        .dt = dt,
        .modifiers = messages.modifiers(&self.input),
        .double_click_time = @as(f32, @floatFromInt(win32.GetDoubleClickTime())) / 1000,
        .theme = fr.theme,
        .animation_info = ui.Input.animationInfo(dt),
        .icon_info = if (fr.fonts.icons) |t| ui.icons.info(t) else .{},
        .clipboard_text = try self.pastedText(events_arena, in.hwnd),
    }));
    fr.clipboard_has_text = clipboard.hasText();
    fr.clipboard_has_image = clipboard_image.hasImage();
    fr.clipboard_image = clipboardImage;
    try fr.build(&self.state, @floatFromInt(in.dpi));
    try self.state.endBuild();
    if (fr.exit_requested) {
        fr.exit_requested = false;
        out.exit = true;
    }
    if (self.surfaces) |*s| try s.place(fr, &self.state);
    self.input.endFrame();
    if (self.state.output.clipboard_text) |text| clipboard.setText(self.gpa, in.hwnd, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // a clipboard another program holds, or bad text, copies nothing
        else => {},
    };
}

fn draw(handle: *Handle, painter: line.Painter, bucket: **const rgl.drawlist.Bucket) callconv(.c) Result {
    const self = of(handle);
    _ = self.frame_arena.reset(.retain_capacity);
    self.bucket = .empty;
    bucket.* = &self.bucket;
    const settings: ui.paint.Settings = switch (painter) {
        .gpu => .{},
        .software => software_paint,
    };
    ui.paint.drawUi(&self.state, self.frame_arena.allocator(), &self.bucket, settings) catch |err| return self.failed(err);
    return .ok;
}

fn next(handle: *Handle, out: *line.Next) callconv(.c) void {
    const self = of(handle);
    out.* = .{
        .again = self.state.animating() or self.frame.queue.pending(),
        .redraw_in_us = self.frame.redraw_in_us,
        .cursor = if (self.state.output.cursor) |c| messages.cursorName(c) else null,
    };
}

fn status(handle: *Handle, text: *const []const u8) callconv(.c) void {
    of(handle).frame.sayForWindow(text.*);
}

fn mayClose(handle: *Handle) callconv(.c) bool {
    return ide.exit_question.mayClose(&of(handle).frame);
}

fn ask(handle: *Handle, question: line.Question, text: *?[:0]const u16) callconv(.c) Result {
    const self = of(handle);
    text.* = self.questionText(question) catch |err| return self.failed(err);
    return .ok;
}

fn questionText(self: *Interface, question: line.Question) Allocator.Error!?[:0]const u16 {
    _ = self.question_arena.reset(.free_all);
    const arena = self.question_arena.allocator();
    const asked = switch (question) {
        // what the session keeps is there again the next time
        .window => if (try self.keptAll()) null else try ide.unsaved.question(&self.frame, arena),
        .tabs => blk: {
            self.asking = self.closing;
            self.closing = null;
            break :blk if (self.asking) |c| try ide.unsaved.closeQuestion(&self.frame, c, arena) else null;
        },
    };
    return std.unicode.utf8ToUtf16LeAllocZ(arena, asked orelse return null) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidUtf8 => L("Save the changes?"),
    };
}

/// Whether the session is written, all that is not saved in it.
fn keptAll(self: *Interface) Allocator.Error!bool {
    self.frame.session.closed = try ide.Session.keep(&self.frame);
    return self.frame.session.closed;
}

fn answer(handle: *Handle, question: line.Question, given: line.Answer, done: *bool) callconv(.c) Result {
    const self = of(handle);
    done.* = self.goOn(question, given) catch |err| return self.failed(err);
    return .ok;
}

/// Goes on with `given`; whether the window may close.
fn goOn(self: *Interface, question: line.Question, given: line.Answer) Allocator.Error!bool {
    const arena = self.question_arena.allocator();
    switch (question) {
        .window => return switch (given) {
            // the status bar says why not
            .save => try ide.unsaved.saveAll(&self.frame, arena),
            .discard => blk: {
                try ide.unfinished.forget(&self.frame);
                break :blk true;
            },
            .cancel => false,
        },
        .tabs => {
            const closing = self.asking orelse return false;
            self.asking = null;
            try ide.unsaved.answerClose(&self.frame, closing, switch (given) {
                .save => .save,
                .discard => .discard,
                .cancel => null,
            });
            return given != .cancel;
        },
    }
}

fn save(handle: *Handle, unsaved: *?[]const u8) callconv(.c) Result {
    const self = of(handle);
    unsaved.* = null;
    if (!self.frame.session.closed) _ = ide.Session.keep(&self.frame) catch |err| return self.failed(err);
    if (self.frame.session.closed) ide.unfinished.forget(&self.frame) catch |err| return self.failed(err);
    self.takePlace();
    const path = self.frame.user_path orelse return .ok;
    const text = self.userText() catch |err| return self.failed(err);
    defer self.gpa.free(text);
    ide.user_file.save(self.gpa, self.io, self.frame.documents.saver, path, text) catch |err| {
        unsaved.* = @errorName(err);
    };
    return .ok;
}

fn userText(self: *Interface) Allocator.Error![]u8 {
    // the lists as they are now, in case the file was edited
    _ = try self.frame.rereadUserFile();
    return self.frame.userText(self.gpa);
}

/// The clipboard's text when an event pastes, in `arena`; none when it
/// cannot be had.
fn pastedText(self: *const Interface, arena: Allocator, hwnd: win32.HWND) Allocator.Error!?[]const u8 {
    for (self.input.events.nodes.items) |n| if (n.v.flags & core.event_flag.paste != 0) {
        return clipboard.getText(arena, hwnd) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => null,
        };
    };
    return null;
}

/// The clipboard's image as a PNG file, in `gpa`; none when it cannot be
/// had.
fn clipboardImage(gpa: Allocator) Allocator.Error!?[]u8 {
    return clipboard_image.getPng(gpa, owner orelse return null) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

test {
    _ = @import("_test/interface.zig");
    _ = @import("_test/over.zig");
    _ = @import("_test/session.zig");
}
