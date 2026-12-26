//! The line between the window and the interface (#781): the one table of
//! functions through which the window (`ui_window.zig`) reaches it
//! (`Interface.zig`), so that the interface can be compiled apart from the
//! window and loaded again while the program runs (#760). What crosses is
//! plain: no function here returns an error, whose number is another one in
//! a program compiled apart, and none lets the other side look into what it
//! keeps.

const std = @import("std");
const rstd = @import("rstd");
const Profile = @import("../ide/terminal/Profiles.zig").Profile;
const Endpoint = @import("../ide/agents/Endpoint.zig");
const Engine = @import("../ide/debugger/Engine.zig");
const Process = @import("../project/Process.zig");
const Pty = @import("../ide/terminal/Pty.zig");
const Whole = @import("../ide/saved/whole.zig").Whole;
const SymbolSettings = @import("../debug/info/symbols.zig").Settings;
const Wake = Process.Wake;

const Bucket = rstd.rgl.drawlist.Bucket;
const win32 = rstd.win32.everything;

/// The interface, as the window knows it.
pub const Handle = opaque {};

pub const Result = enum(u8) {
    ok,
    out_of_memory,
    /// `Table.failure` names the error.
    failed,
};

/// The kinds of windows the interface makes on the window: the design
/// surfaces and a form's preview.
pub const WindowKind = enum(u8) {
    /// A design surface, and the form on it.
    surface,
    form,
    /// An edge of the rubber band, and what is drawn over a form's controls.
    edge,
    marks,
    preview,
};

/// The kinds of controls the interface looks at the messages of.
pub const ControlKind = enum(u8) {
    /// A control on a design surface.
    designed,
    /// A group box on a tab control's page in a preview.
    page_box,
};

/// The window's procedures for the interface's windows, which Windows keeps
/// the addresses of: each passes its messages on to the table's `window` or
/// `control`.
pub const Procedures = struct {
    windows: std.EnumArray(WindowKind, win32.WNDPROC),
    controls: std.EnumArray(ControlKind, win32.SUBCLASSPROC),
};

/// What starting the debugger's engine gave.
pub const EngineResult = enum(u8) {
    ok,
    out_of_memory,
    /// No job object for the converters.
    no_job,
    /// No folder for the RDIs.
    no_folder,
    /// The program's own path is not known.
    no_path,
    no_threads,
};

/// The debugger's part that lasts, as its starter gives it.
pub const Debugger = struct {
    /// Set if the result is `ok`.
    engine: Engine = undefined,
    /// RIPTIDE's program and the folder of the PDBs it fetches, for a debug
    /// adapter of its own; empty where they are not known.
    exe: []const u8 = "",
    symbols_dir: []const u8 = "",
};

/// Starts what has threads that last (#783): they go on through a reload,
/// so their code is the window's. What a starter gives is shared by both
/// sides, whose layouts of it must be the same.
pub const Starters = struct {
    process: Process.Runner,
    terminal: Pty.Starter,
    /// Where RIPTIDE's MCP server meets its clients, and where Claude Code's does.
    agent_pipe: Endpoint.Starter,
    agent_socket: Endpoint.Starter,
    ctx: *anyopaque,
    /// Starts the debugger's engine with the user's symbol settings; given
    /// `ctx`.
    engine: *const fn (ctx: *anyopaque, symbols: *const SymbolSettings, made: *Debugger) callconv(.c) EngineResult,
};

/// What the interface is made from; all of it outlives the interface.
pub const Start = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    cache: *rstd.rgl.font.cache.Cache,
    environ: *const std.process.Environ.Map,
    /// Asks the window for a frame, from any thread.
    wake: Wake,
    procedures: *const Procedures,
    starters: *const Starters,
    /// The user's settings file.
    user_path: ?[]const u8,
    /// The folder opened as the project.
    project: ?[]const u8,
    /// The file shown in a tab.
    open: ?[]const u8,
    /// The terminal's profiles found installed.
    profiles: []const Profile,
    /// RIPTIDE's local folder, where the packages are; none without it.
    local_dir: ?[]const u8,
    /// The value of `_NT_SYMBOL_PATH`, for a user file without a symbol path.
    nt_symbol_path: ?[]const u8,
    /// What the code before kept, in place of the user's file, the project and
    /// the file (#787); what runs in it goes over once the result is `ok`.
    before: ?*const Whole = null,
};

/// What making the interface gave.
pub const Made = struct {
    /// Null unless the result is `ok`.
    handle: ?*Handle = null,
    renderer: Renderer = .auto,
    /// The error's name when the result is `failed`.
    failure: []const u8 = "",
    /// Which default font there is not; the interface is not made.
    no_font: ?NoFont = null,
    /// The user's font that could not be read, if one could not.
    bad_font: ?[]const u8 = null,
    /// The part of `Start.before` that could not be taken.
    lost: []const u8 = "",

    pub const NoFont = struct { main: []const u8, code: []const u8 };
};

/// All that an interface keeps, for its next code (#787).
pub const Written = struct {
    /// What it is in the middle of, where it is; nothing is written then.
    waits: ?[]const u8 = null,
    whole: Whole = .{},
};

/// How the user's file asks for the frames to be drawn.
pub const Renderer = enum(u8) { auto, vulkan, software };

/// The window at a frame.
pub const FrameIn = struct {
    hwnd: win32.HWND,
    width: u32,
    height: u32,
    /// The display's frames a second.
    hz: u32,
    dpi: u32,
};

pub const FrameOut = struct {
    /// Whether to ask before tabs close (`Question.tabs`).
    ask_close: bool = false,
    /// Whether to close the window.
    exit: bool = false,
};

/// After a frame is drawn: what the window does until the next.
pub const Next = struct {
    /// Another frame right away.
    again: bool = false,
    /// Another frame in as many microseconds.
    redraw_in_us: ?u64 = null,
    /// The cursor's name (`IDC_ARROW`), where the frame sets one.
    cursor: ?[*:0]align(1) const u16 = null,
};

/// What a message was to the interface.
pub const Outcome = enum(u8) {
    /// Nothing: Windows gets it.
    passed,
    /// An event, for a new frame to show.
    taken,
    /// The first half of a character, whose second is still to come.
    held,
    /// Taken but lost, for want of memory.
    out_of_memory,
};

pub const Question = enum(u8) {
    /// Whether to save what changed before the window closes.
    window,
    /// Whether to save what only the tabs that `ask_close` was for show.
    tabs,
};

pub const Answer = enum(u8) { save, discard, cancel };

/// With which settings the frame is drawn.
pub const Painter = enum(u8) { gpu, software };

/// What the interface's DLL gives the window (`src/__interface__.zig`), in
/// the split build.
pub const Exports = extern struct {
    table: *const Table,
    /// `layouts.shared` as the DLL was built.
    shared: u64,
    /// The hash of the layout of all that the interface keeps.
    state: u64,
};

pub const Table = struct {
    make: *const fn (start: *const Start, made: *Made) callconv(.c) Result,
    /// Goes on with an interface that another build of this code made, with
    /// the same layouts: only `out_of_memory` can fail it, with nothing changed.
    adopt: *const fn (ui: *Handle) callconv(.c) Result,
    /// Writes what the interface keeps for code with other layouts; it stays
    /// until the next call. Nothing changes.
    write: *const fn (ui: *Handle, out: *Written) callconv(.c) Result,
    /// Has the interface forget what runs, as another made from what it wrote
    /// has it now; `windowGoing` and `end` come next.
    letGo: *const fn (ui: *Handle) callconv(.c) void,
    /// Ends the interface; the window is gone.
    end: *const fn (ui: *Handle) callconv(.c) void,
    /// The name of the error behind the last `failed`; it stays.
    failure: *const fn (ui: *Handle, name: *[]const u8) callconv(.c) void,
    /// The window was made: the design surfaces can be placed on it, and the
    /// debugger can wake it. With `Start.before` it starts nothing and is `ok`.
    windowMade: *const fn (ui: *Handle, hwnd: win32.HWND) callconv(.c) Result,
    /// The window is going, and its children with it.
    windowGoing: *const fn (ui: *Handle) callconv(.c) void,
    /// The window went to a display of `dpi`.
    rescale: *const fn (ui: *Handle, dpi: u32) callconv(.c) Result,
    /// The window came to the front: files may have changed meanwhile.
    activated: *const fn (ui: *Handle) callconv(.c) void,
    /// Whether `msg` was for a dialog of the interface's, and is done with.
    dialogMessage: *const fn (ui: *Handle, msg: *win32.MSG) callconv(.c) bool,
    message: *const fn (ui: *Handle, hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.c) Outcome,
    /// A message of a window of the interface's.
    window: *const fn (kind: WindowKind, hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.c) win32.LRESULT,
    /// A message of a control it looks at the messages of; `data` is what it
    /// was given with (`SetWindowSubclass`).
    control: *const fn (kind: ControlKind, hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, data: usize) callconv(.c) win32.LRESULT,
    /// Builds a frame, which `draw` draws, and `next` ends.
    frame: *const fn (ui: *Handle, in: *const FrameIn, out: *FrameOut) callconv(.c) Result,
    /// Draws the frame built last into `bucket`, which stays until the next
    /// call.
    draw: *const fn (ui: *Handle, painter: Painter, bucket: **const Bucket) callconv(.c) Result,
    next: *const fn (ui: *Handle, out: *Next) callconv(.c) void,
    /// Shows `text` in the status bar.
    status: *const fn (ui: *Handle, text: *const []const u8) callconv(.c) void,
    /// Whether the window may go on closing; if not, the next frame asks.
    mayClose: *const fn (ui: *Handle) callconv(.c) bool,
    /// The text of `question`; null when there is nothing to ask. It stays
    /// until the answer.
    ask: *const fn (ui: *Handle, question: Question, text: *?[:0]const u16) callconv(.c) Result,
    /// Goes on with `answer` to the question asked last; `done` is whether
    /// what it was asked for goes on.
    answer: *const fn (ui: *Handle, question: Question, answer: Answer, done: *bool) callconv(.c) Result,
    /// Writes the session, unless `ask` did for the window, and the user's
    /// file; `unsaved` names the error that kept it from
    /// being written, if one did.
    save: *const fn (ui: *Handle, unsaved: *?[]const u8) callconv(.c) Result,
};
