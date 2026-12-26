//! The window frame of `riptide ui`: a top bar of menus, the panels of its
//! panel tree, and a status bar, built as the RAD Debugger builds its
//! window.
//!
//! After `rd_window_frame` (`src/raddbg/raddbg_core.c`: its set-up, its
//! top-level rectangles and bottom bar), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The top bar
//! is `top_bar.zig`.

const std = @import("std");
const Assist = @import("assist/Assist.zig");
const assist_floating = @import("assist/floating.zig");
const assist_format = @import("assist/format.zig");
const availability = @import("availability.zig");
const build_commands = @import("build_commands.zig");
const code_commands = @import("code_commands.zig");
const commands = @import("commands.zig");
const Debugger = @import("debugger/Debugger.zig");
const debugger_commands = @import("debugger/commands.zig");
const attach_commands = @import("debugger/attach.zig");
const crash_dump = @import("debugger/crash_dump.zig");
const breakpoint_commands = @import("debugger/breakpoint_commands.zig");
const path_map_commands = @import("debugger/path_map_commands.zig");
const samePath = @import("../project/__root__.zig").CompileCommands.samePath;
const memory_view = @import("debugger/memory/view.zig");
const target_commands = @import("debugger/target_commands.zig");
const UserPathMaps = @import("debugger/UserPathMaps.zig");
const user_file = @import("user_file.zig");
const default_bindings = @import("default_bindings.zig");
const default_layout = @import("default_layout.zig");
const designer_view = @import("designer_view.zig");
const design_commands = @import("design_commands.zig");
const designs_mod = @import("designs.zig");
const documents_mod = @import("documents.zig");
const Design = @import("../designer/Design.zig");
const file_actions = @import("file_actions.zig");
const file_tabs = @import("file_tabs.zig");
const find_in_files = @import("find_in_files.zig");
const git_blame = @import("git_blame.zig");
const git_actions = @import("git_actions.zig");
const git_commands = @import("git_commands.zig");
const git_hunks = @import("git_hunks.zig");
const git_diffs_mod = @import("git_diffs.zig");
const git_status = @import("git_status.zig");
const form_resources = @import("form_resources.zig");
const fallback_fonts = @import("fallback_fonts.zig");
const font_settings_mod = @import("font_settings.zig");
const fnt = @import("rstd").rgl.font.cache;
const symbol_settings = @import("symbol_settings.zig");
const dump_setting = @import("dump_setting.zig");
const infer_setting = @import("infer_setting.zig");
pub const renderer_setting = @import("renderer_setting.zig");
const unusual_setting = @import("unusual_setting.zig");
const history_mod = @import("history.zig");
const language_servers = @import("language_servers.zig");
const analysis_mod = @import("analysis.zig");
const new_project_mod = @import("new_project.zig");
const packages_mod = @import("packages.zig");
const tests_view = @import("tests_view.zig");
const line_commands = @import("line_commands.zig");
const linked_undo = @import("linked_undo.zig");
const disk_changes = @import("disk_changes.zig");
const cursor_commands = @import("cursor_commands.zig");
const whitespace = @import("whitespace.zig");
const window_place_setting = @import("window_place.zig");
const output_mod = @import("output.zig");
const palette_items = @import("palette_items.zig");
const popup = @import("popup.zig");
const PopupKeys = @import("PopupKeys.zig");
const problems = @import("problems.zig");
const project_commands = @import("project_commands.zig");
const projects_mod = @import("projects.zig");
const properties_view = @import("properties_view.zig");
const query_bar = @import("query_bar.zig");
const shown = @import("shown.zig");
const UserDebugging = @import("../project/user_debugging.zig").Users;
const ui = @import("../ui/__root__.zig");
const text_view = @import("text_view.zig");
const terminal = @import("terminal/__root__.zig");
const terminal_view = @import("terminal_view.zig");
const agents = @import("agents/__root__.zig");
const theme_commands = @import("theme_commands.zig");
const top_bar_mod = @import("top_bar.zig");
const trust_mod = @import("trust.zig");
const ExitQuestion = @import("exit_question.zig");
const Session = @import("session/Session.zig");
const SessionListing = @import("session/Listing.zig");
const sessions_view = @import("sessions_view.zig");
const trust_button = @import("trust_button.zig");
const toolbox_view = @import("toolbox_view.zig");
const undo_tree_view = @import("undo_tree_view.zig");
const unsaved = @import("unsaved.zig");
const views = @import("views.zig");
const watch_views = @import("debugger/watch/views.zig");
const value_hover = @import("debugger/hover/floating.zig");
const font = @import("rstd").rgl.font.cache;

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const State = core.State;
const core = ui.core;
const flag = core.box_flag;
const panels = ui.panels;
const widgets = ui.widgets;

const Frame = @This();

/// `icons` is the icon font of `ui.icons`, null where none was opened (tests).
/// The faces beside the main font are for Markdown (#524).
pub const Fonts = struct { main: font.Tag, code: font.Tag, icons: ?font.Tag = null, strong: ?font.Tag = null, emphasis: ?font.Tag = null, strong_emphasis: ?font.Tag = null };

/// Shows the file `path` in a tab (`file_tabs.openFile`).
pub const openFile = file_tabs.openFile;

fonts: Fonts,
/// In points at the window's DPI when the screen was first built.
font_size: f32 = 11,
last_dpi: f32 = 0,
tree: *panels.Tree,
panel_frame: panels.Frame,
queue: ui.commands.Queue,
key_map: ui.commands.KeyMap,
/// The palette, and the lister of views the add button opens.
lister: ui.commands.Lister = .{},
/// A binding being changed.
rebind: ui.commands.Rebind = .{},
/// Set while text is edited, for the next frame's keys (`text_edit_mode`).
text_edit_mode: bool = false,
/// Set while text of several lines is edited: Return types a new line.
text_edit_multiline: bool = false,
/// Where files are read and written; none in tests that read no files.
io: ?std.Io = null,
/// The user file, beside which the theme files are kept; none in tests.
user_path: ?[]const u8 = null,
/// Set when the font settings change, for the next build to open them.
fonts_changed: bool = false,
/// The files open.
documents: documents_mod.Documents,
/// The forms open.
designs: designs_mod.Designs,
/// Where the designer views showed their forms in the last build, for the
/// window to place the forms' surfaces there.
placements: std.ArrayList(Placement) = .empty,
/// The project open, and the recent ones.
projects: projects_mod.Projects,
/// The debugger's engine and what it said (#250).
debugger: Debugger,
/// What the project's build wrote, for the Output view.
output: output_mod.Output,
/// The language servers of the project.
servers: language_servers.Servers,
/// The static analysis of the project, in the background (#37).
analysis: analysis_mod.Analysis,
/// The build's problems and the servers', and the one gone to last.
problem_list: problems.List,
problem_cursor: problems.Cursor = .{},
/// The places gone to, for going back and forward.
history: history_mod.History,
/// What the language servers say as code is written: completion, the
/// call helper and hover.
assist: Assist,
/// Find in Files: what is searched for, how, and what was found.
find: find_in_files.Find,
/// A run of `zig init` for New Project, while it goes on.
new_project: new_project_mod.Run = .{},
/// What the last run of the build's test step said.
tests: tests_view.History,
/// The project's git status, for the Git view.
git: git_status.Git,
/// The diffs the Git Diff tabs show.
git_diffs: git_diffs_mod.Diffs,
/// The Git view's changes to the repository, one at a time.
git_writes: git_actions.Writes,
/// The blames the text tabs show.
git_blames: git_blame.Blames,
/// The shells of the Terminal tabs.
terminals: terminal.Terminals,
/// RIPTIDE's MCP server, for the agents of the terminal tabs.
mcp: agents.Mcp,
/// Claude Code's `ide` server, for its tabs (#464).
claude_ide: agents.ClaudeIde,
/// The files as they were when the first agent's tab started (#458).
agent_changes: agents.Changes,
/// The agents of the Agent Client Protocol in Agent tabs (#467).
acp: agents.acp.Agents,
/// The projects in which agents act without asking (#588).
trust: trust_mod.Trust,
/// The user's file path maps (#731).
user_path_maps: UserPathMaps,
user_debugging: UserDebugging,
/// A change made that the user's file does not have, as it could not be
/// written.
user_unsaved: bool = false,
/// The package index cached, the packages installed, and the job on them.
packages: packages_mod.Packages,
/// The panel that last showed a text or designer tab with the focus, by ID.
last_text_panel: panels.Panel.Id = 0,
/// The text tab that last had the focus, by ID.
last_text_tab: panels.Panel.Id = 0,
/// The designer tab that last had the focus, by ID.
last_design_tab: panels.Panel.Id = 0,
/// The agent's tab, a terminal's or an Agent tab, that last had the focus
/// or was last opened, by ID (#539).
last_agent_tab: panels.Panel.Id = 0,
/// Whether the Undo Tree view shows the designer's tree: a designer tab
/// had the focus since the last text tab.
undo_tree_design: bool = false,
/// A text tab's undo or redo waiting for whether the other file's half of
/// its designer step goes too (`linked_undo.zig`).
link_asked: ?linked_undo.Asked = null,
/// A text tab's document whose file changed on disk while it has changes
/// not saved, waiting for which to keep (`disk_changes.zig`).
disk_asked: ?*documents_mod.Document = null,
/// Whether keys may answer the question asked over the window (#515).
popup_keys: PopupKeys = .{},
/// The project's stale count when the documents' files were last looked at.
disk_checked: u64 = 0,
/// When the terminals' output has them looked at (`disk_changes.zig`).
terminal_watch: disk_changes.Watch = .{},
/// What the shell does with files (`file_actions.zig`), given by the window.
shell: ?file_actions.Shell = null,
/// Text a command put on the clipboard, in the frame's arena, for the build.
copy_text: ?[]const u8 = null,
/// Whether the clipboard holds text, for paste; the window sets it each frame.
clipboard_has_text: bool = true,
/// Whether it holds an image, and how to have it, as a PNG file (#535);
/// the window sets both.
clipboard_has_image: bool = false,
clipboard_image: ?*const fn (gpa: Allocator) Allocator.Error!?[]u8 = null,
/// Set by a view that changes with time alone (a blinking cursor): another
/// frame is wanted after this many microseconds, which the window waits.
redraw_in_us: ?u64 = null,
/// Whether the window had the focus, and a menu was open, at the last build.
window_focused: bool = true,
menu_open: bool = false,
/// Set by `exit`; the window closes.
exit_requested: bool = false,
/// Asked before the window closes with live processes (#611).
exit_question: ExitQuestion = .{},
/// A close of tabs that waits for the window to ask whether to save what
/// only they show (`unsaved.closeQuestion`).
close_asked: ?unsaved.Closing = null,
/// The answer to that question, for the close to go on.
close_answer: ?unsaved.CloseAnswer = null,
/// The user's theme, and the fonts their file names.
theme_settings: ui.themes.Settings,
font_settings: font_settings_mod.Settings,
/// The symbol path and downloads, which the debugger's engine starts with.
symbols: symbol_settings.Owned,
/// How the window draws; read at its start.
renderer: renderer_setting.Renderer = .auto,
/// Which unusual characters the text tabs that mark them mark (#598).
unusual_marking: unusual_setting.Marking = .relaxed,
/// The debugger infers what a function was given where the debug
/// information does not say (#632).
infer_parameters: bool = true,
/// A crash dump written has all the program's memory.
full_memory_crash_dumps: bool = false,
/// Where the window was when it closed last; the window sets it as it closes.
window_place: ?window_place_setting.Place = null,
/// What is kept on the disk to open again as it was left (#772).
session: Session,
/// The sessions of all projects, for the Sessions view (#896).
sessions: SessionListing,
/// Built from `theme_settings` in one of `theme_arenas`; the other holds
/// the one before, which the last build used.
theme: core.Theme = .{},
theme_arenas: [2]std.heap.ArenaAllocator,
theme_arena: u1 = 0,
/// The command last run that is listed, or what it said, for the status bar.
status: []const u8 = "Ready",
status_buf: [512]u8 = undefined,
/// Whether the window said it (`sayForWindow`).
status_of_window: bool = false,

/// A form shown in a designer view, and where in the window.
pub const Placement = struct { design: *Design, rect: Bounds };

/// The frame with the panels and key bindings of `user`, the user file's
/// config text: the default layout without one or when it has no panels,
/// and the default bindings when it has none. `self` must not move
/// afterward: the views are given it.
pub fn init(self: *Frame, gpa: Allocator, fonts: Fonts, user: ?[]const u8) Allocator.Error!void {
    var key_map = (if (user) |text| try ui.commands.KeyMap.read(gpa, text) else null) orelse
        try ui.commands.KeyMap.fromEntries(gpa, &default_bindings.entries);
    errdefer key_map.deinit();
    const tree = try gpa.create(panels.Tree);
    errdefer gpa.destroy(tree);
    tree.* = if (user) |text| panels.config.read(gpa, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoPanels => try default_layout.build(gpa),
    } else try default_layout.build(gpa);
    var theme_settings = if (user) |text| try ui.themes.Settings.read(gpa, text) else ui.themes.Settings.init(gpa);
    errdefer theme_settings.deinit();
    var fonts_named = if (user) |text| try font_settings_mod.read(gpa, text) else font_settings_mod.Settings{ .gpa = gpa };
    errdefer fonts_named.deinit();
    var symbols = if (user) |text| try symbol_settings.Owned.read(gpa, text) else symbol_settings.Owned.init(gpa);
    errdefer symbols.deinit();
    const renderer: renderer_setting.Renderer = if (user) |text| try renderer_setting.read(gpa, text) else .auto;
    const unusual_marking: unusual_setting.Marking = if (user) |text| try unusual_setting.read(gpa, text) else .relaxed;
    const infer_parameters = if (user) |text| try infer_setting.read(gpa, text) else true;
    const full_memory_crash_dumps = if (user) |text| try dump_setting.read(gpa, text) else false;
    const session: Session = try .init(gpa, user);
    var theme_arenas: [2]std.heap.ArenaAllocator = .{ .init(gpa), .init(gpa) };
    errdefer for (&theme_arenas) |*a| a.deinit();
    const theme = try theme_settings.build(theme_arenas[0].allocator(), null);
    var output: output_mod.Output = try .init(gpa);
    errdefer output.deinit();
    var find: find_in_files.Find = try .init(gpa);
    errdefer find.deinit();
    self.* = .{
        .theme_settings = theme_settings,
        .font_settings = fonts_named,
        .symbols = symbols,
        .renderer = renderer,
        .unusual_marking = unusual_marking,
        .infer_parameters = infer_parameters,
        .full_memory_crash_dumps = full_memory_crash_dumps,
        .session = session,
        .theme = theme,
        .theme_arenas = theme_arenas,
        .fonts = fonts,
        .tree = tree,
        .panel_frame = undefined,
        .queue = .init(gpa),
        .key_map = key_map,
        .documents = .init(gpa),
        .designs = .init(gpa, &self.documents),
        .projects = .init(gpa),
        .debugger = .init(gpa),
        .output = output,
        .servers = .init(gpa),
        .analysis = .init(gpa),
        .problem_list = .init(gpa),
        .history = .init(gpa),
        .assist = .init(gpa),
        .find = find,
        .tests = .init(gpa),
        .git = .init(gpa),
        .git_diffs = .init(gpa),
        .git_writes = .init(gpa),
        .git_blames = .init(gpa),
        .terminals = .init(gpa),
        .mcp = .{ .gpa = gpa },
        .claude_ide = .init(gpa),
        .agent_changes = .init(gpa),
        .acp = .init(gpa),
        .trust = .init(gpa),
        .user_path_maps = .init(gpa),
        .user_debugging = .init(gpa),
        .packages = .init(gpa),
        .sessions = .init(gpa),
    };
    self.panel_frame = .init(gpa, tree, &views.rules, &self.queue, &commands.table);
    self.panel_frame.user = self;
    if (user) |text| try self.projects.readRecent(text);
    if (user) |text| try self.packages.read(text);
    if (user) |text| self.window_place = try window_place_setting.read(gpa, text);
    if (user) |text| try self.terminals.profiles.read(text);
    if (user) |text| try self.acp.profiles.read(text);
    if (user) |text| {
        try self.trust.read(text);
        _ = try self.user_path_maps.read(text);
        try self.user_debugging.readAll(text);
    }
    self.bind(null);
}

/// Has the files the user's saves write copied to `folder` first (`Saver`).
pub fn keepCopiesIn(self: *Frame, folder: ?[]const u8) void {
    self.documents.saver = .{ .folder = folder };
    self.projects.saver = self.documents.saver;
}

/// Sets what the frame keeps that points into the program: its functions
/// and tables. After a reload of this code (#760) the frame is as the old
/// code left it, and this alone makes it use the new. What points there
/// and is kept anywhere under the frame is set here (`_test/bind.zig`
/// finds what is not).
pub fn bind(self: *Frame, io: ?std.Io) void {
    self.io = io;
    self.panel_frame.rules = &views.rules;
    self.panel_frame.specs = &commands.table;
    self.panel_frame.bindings = self.listerContext().bindings;
    self.panel_frame.availability = availability.of(self);
    self.mcp.bind(&agents.tools.list, agents.tools.answer);
    self.claude_ide.bind();
    self.debugger.tables.forget();
}

/// Builds `theme` from `theme_settings`, the project's theme and the
/// theme file the one chosen names, keeping the one before for the build
/// that may still read it.
pub fn applyTheme(self: *Frame) Allocator.Error!void {
    self.theme_arena ^= 1;
    const arena = &self.theme_arenas[self.theme_arena];
    _ = arena.reset(.retain_capacity);
    const a = arena.allocator();
    const project = try theme_commands.projectTheme(self);
    const chosen = ui.themes.Settings.chosen(&self.theme_settings, project);
    self.theme = try ui.themes.Settings.buildWindow(a, &self.theme_settings, project, try theme_commands.themeFile(self, chosen, a));
}

pub fn deinit(self: *Frame) void {
    const gpa = self.panel_frame.gpa;
    // first, as it kills what it debugs
    self.debugger.deinit();
    self.session.deinit(self.io);
    for (&self.theme_arenas) |*a| a.deinit();
    self.font_settings.deinit();
    self.symbols.deinit();
    self.theme_settings.deinit();
    self.output.deinit();
    self.assist.deinit();
    self.find.deinit();
    self.new_project.deinit(gpa);
    self.tests.deinit();
    self.git.deinit();
    self.git_diffs.deinit();
    self.git_writes.deinit();
    self.git_blames.deinit();
    self.terminals.deinit();
    self.acp.deinit();
    // after the agents' tabs
    self.mcp.deinit();
    self.claude_ide.deinit(self.io);
    self.agent_changes.deinit();
    self.trust.deinit();
    self.user_path_maps.deinit();
    self.user_debugging.deinit();
    self.packages.deinit();
    self.sessions.deinit();
    self.problem_list.deinit();
    self.history.deinit();
    self.analysis.deinit();
    self.servers.deinit();
    self.projects.deinit();
    self.placements.deinit(gpa);
    self.designs.deinit();
    self.documents.deinit();
    self.panel_frame.deinit();
    self.queue.deinit();
    self.key_map.deinit();
    self.tree.deinit();
    gpa.destroy(self.tree);
}

/// Builds the frame's boxes between `beginBuild` and `endBuild`; `dpi` is
/// the window's now. The commands they ask for run at `runCommands`.
pub fn build(self: *Frame, s: *State, dpi: f32) core.Error!void {
    // a new DPI scales the font size, as the reference keeps it in whole points
    if (self.last_dpi == 0) self.last_dpi = dpi;
    if (dpi != self.last_dpi) {
        self.font_size = std.math.clamp(@trunc(self.font_size * dpi / self.last_dpi), 6, 72);
        self.last_dpi = dpi;
    }
    if (self.fonts_changed) try self.openFonts(s);
    if (debugger_commands.animating(self)) s.is_animating = true;
    if (self.terminals.behind) s.is_animating = true;
    self.redraw_in_us = null;
    // a check that waits for the text to rest
    if (self.analysis.redraw_in_us) |us| self.redrawIn(us);
    self.terminals.now_us = s.input.now_us;
    if (self.copy_text) |t| {
        s.output.clipboard_text = try s.buildArena().dupe(u8, t);
        self.copy_text = null;
    }
    // the files read on threads that are done become documents
    try self.documents.poll(self.io);
    // the files written meanwhile by other programs are read again
    disk_changes.watch(self, s.input.now_us);
    try disk_changes.check(self);
    // the forms whose files changed are read again
    if (try self.designs.sync()) |why| self.setStatus(why);
    const fs = self.font_size;
    self.placements.clearRetainingCapacity();
    _ = try s.push(.font, self.fonts.main);
    _ = try s.push(.font_size, fs);
    _ = try s.push(.text_padding, @floor(fs * 0.3));
    _ = try s.push(.pref_width, .px(@floor(fs * 20), 1));
    _ = try s.push(.pref_height, .px(@floor(fs * 3), 1));
    _ = try s.push(.blur_size, 10);
    _ = try s.push(.text_raster_flags, .{ .smooth = true, .hinted = true });

    const window_rect = s.input.client_rect;
    const window_dim = window_rect.size();
    const edge = fs * 0.2;
    const bar = @floor(fs * 3);
    const top_bar: Bounds = .{ .min = window_rect.min, .max = .{ .x = window_rect.max.x, .y = window_rect.min.y + bar } };
    const bottom_bar: Bounds = .{ .min = .{ .x = window_rect.min.x, .y = window_dim.y - bar }, .max = window_rect.max };
    const content = (Bounds{ .min = .{ .x = window_rect.min.x, .y = top_bar.max.y + edge * 1.5 }, .max = .{ .x = window_rect.max.x, .y = bottom_bar.min.y } }).pad(-edge);

    // the questions asked over everything, first of all
    try popup.build(self, s, window_rect);
    // first, as the reference builds its floating views, so it takes the events first
    var lister_ctx = self.listerContext();
    lister_ctx.items = try palette_items.of(self, s.buildArena());
    if (try self.lister.build(s, lister_ctx, content, window_rect)) |c| {
        if (c.is_item) try self.queue.push(c.name, .{ .string = c.string }) else try self.panel_frame.pushRun(c.name);
    }
    if (self.lister.open) self.text_edit_mode = true;
    const settings = try self.panel_frame.buildTabSettings(s, content, window_rect);
    if (settings.editing) self.text_edit_mode = true;
    if (settings.bad_font_size) self.setStatus("A font size is a whole number of points, from 6 to 72.");
    self.panel_frame.query_open = self.lister.open or self.panel_frame.tab_settings.open or popup.open(self);
    try value_hover.build(self, s, window_rect);
    try assist_floating.build(self, s, window_rect);
    try self.debugger.tables.offers.build(s, window_rect, .{ .code = self.fonts.code, .main = self.fonts.main });
    try top_bar_mod.build(self, s, top_bar);
    try self.bottomBar(s, bottom_bar);
    // set again by a Terminal tab that has the keyboard
    self.terminals.keys_tab = 0;
    try self.panel_frame.build(s, content);
    if (self.panel_frame.attention.drawn) self.redrawIn(panels.Attention.step_us);
    // the agents' tool calls, from the state the views were built from
    if (try self.mcp.answerCalls(self, s.buildArena())) s.is_animating = true;
    if (try self.claude_ide.endFrame(self, s.buildArena())) s.is_animating = true;
    if (self.debugger.rich_hover.endFrame()) s.is_animating = true;
    // the evaluator lets go of the engine's caches until the next frame
    self.debugger.tables.evaluator.release();
    // for the next frame's events
    self.window_focused = s.input.window_focused;
    self.menu_open = s.anyCtxMenuIsOpen();
    try Session.follow(self, s.input.now_us);
}

/// Asks for a frame after `us` microseconds, or sooner if another asked.
pub fn redrawIn(self: *Frame, us: u64) void {
    self.redraw_in_us = @min(us, self.redraw_in_us orelse us);
}

/// Starts a frame: the window's `events` become commands, which run, and
/// the events of those that make some go back to `events`, in `arena`, for
/// the build (`rd_frame` before it builds the windows).
pub fn beginFrame(self: *Frame, events: *core.EventList, arena: Allocator) Allocator.Error!void {
    var raw = events.*;
    events.* = .empty;
    // Return stays bound unless text of several lines is edited
    const hotkeys: ui.commands.dispatch.TextHotkeys = .{ .all = !self.text_edit_mode, .multiline = !self.text_edit_multiline };
    self.text_edit_mode = false;
    self.text_edit_multiline = false;
    try self.projects.poll(self.io);
    try build_commands.poll(self);
    try debugger_commands.poll(self, arena);
    try new_project_mod.poll(self, arena);
    try packages_mod.poll(self);
    try language_servers.poll(self, arena);
    try analysis_mod.poll(self, arena);
    try self.assist.poll(self, arena);
    try git_status.poll(self, arena);
    try git_diffs_mod.poll(self);
    try git_actions.poll(self);
    try git_blame.poll(self, arena);
    try problems.poll(self);
    try self.terminals.poll(self.tree);
    try self.mcp.poll(arena);
    try self.claude_ide.poll(self, arena);
    _ = try self.acp.poll(self, arena);
    // before the terminal or the bindings take the keys
    self.popup_keys.watch(&raw, popup.open(self));
    try self.terminals.takeKeys(&raw, arena);
    try self.rebind.consume(&self.key_map, &raw);
    self.panel_frame.menu_bar.consume(&raw, &self.key_map, self.window_focused, self.menu_open);
    try ui.commands.dispatch.consume(&self.queue, &self.key_map, &raw, panels.commands.regsFromTree(self.tree), hotkeys);
    try self.runCommands(events, arena);
    trust_mod.poll(self);
}

/// Runs the commands queued, in order, those they queue included (the
/// command loop of `rd_frame`); those that make events push them to
/// `events`, in `arena`.
pub fn runCommands(self: *Frame, events: *core.EventList, arena: Allocator) Allocator.Error!void {
    var wrote = false;
    while (self.queue.next()) |c| {
        // a command acts on the forms as their files are
        if (try self.designs.sync()) |why| self.setStatus(why);
        // the Files view shows what these write
        wrote = wrote or writes(c.name);
        if (try ui.commands.controls.run(events, arena, c)) continue;
        if (ui.commands.Spec.fromName(&commands.table, c.name)) |spec| if (spec.list_in_ui) {
            self.status = spec.display_name;
        };
        if (try theme_commands.run(self, c, arena)) continue;
        if (self.lister.run(c)) {
            // a query takes the keyboard from the menu bar, and cancels the others
            self.panel_frame.menu_bar.leave();
            self.panel_frame.tab_settings.close();
            continue;
        }
        if (unsaved.closingOf(c)) |closing| if (try unsaved.holdClose(self, closing, arena)) continue;
        if (try self.panel_frame.run(c)) {
            if (self.panel_frame.tab_settings.open) self.lister.open = false;
            continue;
        }
        if (std.mem.eql(u8, c.name, @tagName(panels.commands.Kind.reset_to_default_panels))) {
            self.panel_frame.resetTree(try default_layout.build(self.panel_frame.gpa));
            continue;
        }
        if (std.meta.stringToEnum(build_commands.Kind, c.name)) |kind| {
            try build_commands.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(target_commands.Kind, c.name)) |kind| {
            try target_commands.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(breakpoint_commands.Kind, c.name)) |kind| {
            try breakpoint_commands.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(path_map_commands.Kind, c.name)) |kind| {
            try path_map_commands.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(attach_commands.Kind, c.name)) |kind| {
            try attach_commands.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(crash_dump.Kind, c.name)) |kind| {
            try crash_dump.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(debugger_commands.Kind, c.name)) |kind| {
            try debugger_commands.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(file_actions.Kind, c.name)) |kind| {
            try file_actions.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(new_project_mod.Kind, c.name)) |kind| {
            try new_project_mod.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(find_in_files.Kind, c.name)) |kind| {
            try find_in_files.command(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(code_commands.Kind, c.name)) |kind| {
            try code_commands.run(self, kind, c.regs, arena);
            continue;
        }
        if (std.meta.stringToEnum(line_commands.Kind, c.name)) |kind| {
            try line_commands.run(self, kind, c.regs.tab);
            continue;
        }
        if (std.meta.stringToEnum(cursor_commands.Kind, c.name)) |kind| {
            try cursor_commands.run(self, kind, c.regs.tab);
            continue;
        }
        if (std.mem.eql(u8, c.name, "toggle_blame")) {
            try git_blame.toggle(self, c.regs.tab);
            continue;
        }
        if (std.mem.eql(u8, c.name, "restart_terminal")) {
            try terminal_view.restart(self, c.regs.tab);
            continue;
        }
        if (std.mem.eql(u8, c.name, "new_terminal")) {
            try terminal_view.newTerminal(self, c.regs.string, c.regs.ui_key);
            continue;
        }
        if (std.mem.eql(u8, c.name, agents.reference.spec.name)) {
            try agents.reference.send(self, c.regs.tab, arena);
            continue;
        }
        if (std.mem.eql(u8, c.name, "new_agent_terminal")) {
            try terminal_view.newAgentTerminal(self, c.regs.string, c.regs.ui_key, arena);
            continue;
        }
        if (std.meta.stringToEnum(agents.acp.commands.Kind, c.name)) |kind| {
            try agents.acp.commands.run(self, kind, c.regs.tab, c.regs.string, c.regs.ui_key, arena);
            continue;
        }
        if (std.mem.eql(u8, c.name, undo_tree_view.specs[0].name)) {
            try undo_tree_view.goTo(self, c.regs.tab, c.regs.string);
            continue;
        }
        if (std.mem.eql(u8, c.name, undo_tree_view.specs[1].name)) {
            try undo_tree_view.goToDesign(self, c.regs.tab, c.regs.string);
            continue;
        }
        if (std.meta.stringToEnum(packages_mod.Kind, c.name)) |kind| {
            try packages_mod.run(self, kind, c.regs.string, arena);
            continue;
        }
        if (std.meta.stringToEnum(sessions_view.Kind, c.name)) |kind| {
            try sessions_view.run(self, kind, c.regs.string, arena);
            continue;
        }
        if (std.mem.eql(u8, c.name, "refresh_git")) {
            self.git.refresh = true;
            continue;
        }
        if (std.meta.stringToEnum(git_commands.Kind, c.name)) |kind| {
            try git_commands.run(self, kind, c.regs.tab, c.regs.string, c.regs.ui_key);
            continue;
        }
        if (std.meta.stringToEnum(git_hunks.Kind, c.name)) |kind| {
            try git_hunks.run(self, kind, c.regs.tab, c.regs.string);
            continue;
        }
        if (std.meta.stringToEnum(whitespace.Kind, c.name)) |kind| {
            try whitespace.run(self, kind, c.regs.tab);
            continue;
        }
        if (std.meta.stringToEnum(design_commands.Kind, c.name)) |kind| {
            try self.runDesignCommand(kind, c.regs.tab, c.regs.string, arena);
            continue;
        }
        if (try memory_view.findOf(self, c.regs.tab)) |st| if (st.run(c.name)) continue;
        switch (std.meta.stringToEnum(commands.Kind, c.name) orelse continue) {
            .exit => self.exit_requested = true,
            .open => if (c.regs.string.len != 0) try file_tabs.openFile(self, c.regs.string) else try file_tabs.openQuery(self, c.regs.tab, .open),
            .open_project => if (c.regs.string.len != 0) try project_commands.openProject(self, c.regs.string) else try file_tabs.openQuery(self, c.regs.tab, .open_project),
            .open_recent_project => if (c.regs.string.len != 0) try project_commands.openProject(self, c.regs.string) else {
                self.lister.openItems(palette_items.recent_projects, c.regs.ui_key);
                self.panel_frame.menu_bar.leave();
            },
            .project_settings => try project_commands.openSettings(self),
            .search, .search_backwards, .replace, .goto_line => if (self.textTab(c.regs.tab)) |t| {
                const q = &(try self.panel_frame.states.get(text_view.TabState, t.id)).query;
                const kind = std.meta.stringToEnum(query_bar.Kind, c.name) orelse continue;
                q.begin(kind, switch (kind) {
                    .search, .search_backwards => q.needle(),
                    .replace => q.with(),
                    .goto_line, .open, .open_project, .save_as, .new_form, .rename, .filter, .rename_file, .new_file, .new_folder, .find_in_files, .replace_in_files, .find_include, .find_exclude, .new_project, .new_minimal_project, .add_target, .add_breakpoint, .goto_address, .find_in_memory, .open_crash_dump, .open_crash_dump_in_engine, .write_crash_dump => "",
                });
            } else if (std.mem.eql(u8, c.name, "search")) {
                // a watch table's filter
                try watch_views.openFilter(self, c.regs.tab);
            },
            .find_next, .find_prev => if (self.textTab(c.regs.tab)) |t| {
                const d = self.documents.find(t.expr) orelse continue;
                const st = try self.panel_frame.states.get(text_view.TabState, t.id);
                if (try ui.editor.find.next(self.documents.gpa, &d.buf, st.query.needle(), std.mem.eql(u8, c.name, "find_prev"))) {
                    st.ed.contain_cursor = true;
                } else self.status = "Not found";
            },
            .replace_all => if (self.textTab(c.regs.tab)) |t| {
                const d = self.documents.find(t.expr) orelse continue;
                const q = &(try self.panel_frame.states.get(text_view.TabState, t.id)).query;
                const n = ui.editor.find.replaceAll(self.documents.gpa, &d.buf, q.needle(), q.with()) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.RangeOutsideText, error.RangesOverlap => std.debug.panic("a replacement was out of order: {t}", .{err}),
                };
                self.status = if (n == 0) "Not found" else "Replaced";
            },
            .save => if (self.textTab(c.regs.tab)) |t| {
                const d = self.documents.find(t.expr) orelse continue;
                const io = self.io orelse continue;
                // formatted first where the project says, then saved again
                if (!std.mem.eql(u8, c.regs.string, assist_format.formatted) and (try self.projects.get(io)).settings.format_on_save) {
                    if (try assist_format.begin(self, arena, d, t, false, true)) continue;
                }
                try whitespace.beforeSave(self, d, t);
                self.documents.save(io, d) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => |e| self.setStatus(try arena.print("Not saved: {s}", .{documents_mod.notSaved(e)})),
                };
                if (try self.projects.saved(io, d.path)) try self.applyTheme();
                if (samePath(d.path, self.user_path orelse "")) _ = try self.rereadUserFile();
            } else if (self.commandDesign(c.regs.tab)) |d| {
                const io = self.io orelse continue;
                if (d.busy) continue;
                if (try form_resources.save(self, d, io, arena)) |why| self.setStatus(why);
            },
            // a field being edited has no history of its own; the form is left alone
            .undo, .redo => if (properties_view.fieldEdited(self, c.regs.tab)) {} else if (self.textTab(c.regs.tab)) |t| {
                try linked_undo.run(self, t, if (std.mem.eql(u8, c.name, "undo")) .undo else .redo);
            } else if (self.commandDesign(c.regs.tab)) |d| {
                try design_commands.undo(d, if (std.mem.eql(u8, c.name, "undo")) .undo else .redo);
            },
            .older_text_state, .newer_text_state => if (self.textTab(c.regs.tab)) |t| {
                const d = self.documents.find(t.expr) orelse continue;
                const done = if (std.mem.eql(u8, c.name, "older_text_state")) try d.buf.older() else try d.buf.newer();
                if (done) (try self.panel_frame.states.get(text_view.TabState, t.id)).ed.contain_cursor = true;
            },
            .inc_view_font_size, .dec_view_font_size => if ((if (c.regs.tab != 0) self.tree.tabFromId(c.regs.tab) else self.tree.focused.selected_tab)) |t| {
                const now = panels.View.fontSize(t) orelse self.font_size;
                const step: f32 = if (std.mem.eql(u8, c.name, "inc_view_font_size")) 1 else -1;
                try panels.View.setFontSize(self.tree, t, now + step);
            },
            .inc_window_font_size => self.font_size = @min(self.font_size + 1, 72),
            .dec_window_font_size => self.font_size = @max(self.font_size - 1, 6),
            .reset_to_default_bindings => {
                const map: ui.commands.KeyMap = try .fromEntries(self.key_map.gpa, &default_bindings.entries);
                self.key_map.deinit();
                self.key_map = map;
            },
        }
    }
    self.panel_frame.pruneStates();
    shown.release(self);
    if (wrote) self.projects.markStale();
}

/// Whether the command `name` may write a file.
fn writes(name: []const u8) bool {
    for ([_][]const u8{ "save", "save_as", "new_form", "project_settings" }) |w| if (std.mem.eql(u8, name, w)) return true;
    return false;
}

/// Runs a designer command in tab `id`.
fn runDesignCommand(self: *Frame, kind: design_commands.Kind, id: panels.Panel.Id, path: []const u8, arena: Allocator) Allocator.Error!void {
    switch (kind) {
        .view_code => try file_tabs.switchView(self, id, .code),
        .view_designer => try file_tabs.switchView(self, id, .designer),
        .new_form => try file_tabs.newForm(self, path, arena),
        .save_as => if (self.commandDesignTab(id)) |t| try file_tabs.saveAs(self, t, path, arena),
        // in a text tab, the lines are copied as Duplicate Lines copies them (#300)
        .duplicate => if (self.textTab(id) != null) try line_commands.run(self, .duplicate_lines, id) else if (self.commandDesign(id)) |d| try design_commands.run(d, kind),
        else => if (self.commandDesign(id)) |d| try design_commands.run(d, kind),
    }
}

/// The text tab `id`, if it is one.
pub fn textTab(self: *Frame, id: panels.Panel.Id) ?*panels.Tab {
    const t = self.tree.tabFromId(id) orelse return null;
    return if (std.mem.eql(u8, t.view, text_view.name)) t else null;
}

/// The form of the designer tab `id`, if it is one and shows a form.
pub fn designOfTab(self: *Frame, id: panels.Panel.Id) ?*Design {
    const t = self.tree.tabFromId(id) orelse return null;
    if (!std.mem.eql(u8, t.view, designer_view.name)) return null;
    const entry = self.designs.find(t.expr) orelse return null;
    return entry.design();
}

/// The form a command run in tab `id` acts on: a designer tab's, or for the
/// toolbox and the properties, the form they show.
pub fn commandDesign(self: *Frame, id: panels.Panel.Id) ?*Design {
    const t = self.commandDesignTab(id) orelse return null;
    return self.designOfTab(t.id);
}

/// The designer tab a command run in tab `id` acts on: that tab, or for
/// the toolbox and the properties, the one they show.
fn commandDesignTab(self: *Frame, id: panels.Panel.Id) ?*panels.Tab {
    const t = self.tree.tabFromId(id) orelse return null;
    if (std.mem.eql(u8, t.view, designer_view.name)) return t;
    const shows_target = std.mem.eql(u8, t.view, toolbox_view.name) or std.mem.eql(u8, t.view, properties_view.name);
    if (!shows_target) return null;
    const target = self.tree.tabFromId(self.last_design_tab) orelse return null;
    return if (std.mem.eql(u8, target.view, designer_view.name)) target else null;
}

/// The form of the designer tab that last had the focus, which the toolbox
/// and the properties act on, while it is open.
pub fn targetDesign(self: *Frame) ?*Design {
    return self.designOfTab(self.last_design_tab);
}

/// Opens the fonts the settings name, in the state's font cache, as they
/// changed; what cannot be read goes to the status bar.
fn openFonts(self: *Frame, s: *State) Allocator.Error!void {
    const cache = s.font_cache orelse return;
    const io = self.io orelse return;
    self.fonts_changed = false;
    const opened = self.font_settings.open(s.buildArena(), cache, io) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // a carried font; a test opens them all
        error.FontInvalid => return,
    };
    self.fonts.main = opened.main;
    self.fonts.code = opened.code;
    self.fonts.strong = opened.faces.strong;
    self.fonts.emphasis = opened.faces.emphasis;
    self.fonts.strong_emphasis = opened.faces.strong_emphasis;
    if (opened.failed) |p| self.setStatus(try s.buildArena().print("The font {s} could not be read; the default is used", .{p}));
    const others = try fallback_fonts.open(s.buildArena(), cache, io, self.font_settings.fallback_fonts, try self.packages.fonts(s.buildArena()));
    // setting them drops every glyph and run
    if (!std.mem.eql(fnt.Tag, others.tags, cache.fallbacks.items)) try cache.setFallbacks(others.tags);
    if (others.failed) |p| self.setStatus(try s.buildArena().print("The fallback font {s} could not be read", .{p}));
}

/// Shows `text` in the status bar, cut to fit its buffer.
pub fn setStatus(self: *Frame, text: []const u8) void {
    var n = @min(text.len, self.status_buf.len);
    // not within a character
    while (n < text.len and n > 0 and text[n] & 0xc0 == 0x80) n -= 1;
    @memcpy(self.status_buf[0..n], text[0..n]);
    self.status = self.status_buf[0..n];
    self.status_of_window = false;
}

/// Shows what the window says, as of a new interface (`gui/live.zig`), which
/// the end of the build that made that leaves standing (`endStatus`).
pub fn sayForWindow(self: *Frame, text: []const u8) void {
    self.setStatus(text);
    self.status_of_window = true;
}

/// Shows how a build ended.
pub fn endStatus(self: *Frame, how: []const u8) void {
    var buf: [512]u8 = undefined;
    // a command's name is put there without `setStatus`
    if (!self.status_of_window or self.status.ptr != &self.status_buf) return self.setStatus(how);
    self.setStatus(std.mem.print(&buf, "{s}. {s}", .{ how, self.status }) catch how);
}

/// The user file's config text: the layout, the key bindings, the theme,
/// the fonts, the symbol settings, the recent projects, the package index,
/// the terminal's settings, the agents', the trusted projects, the file
/// path maps, the type views, the renderer, which unusual characters are
/// marked, whether the session is kept and where the window was.
pub fn userText(self: *const Frame, gpa: Allocator) Allocator.Error![]u8 {
    const layout = try panels.config.write(gpa, self.tree);
    defer gpa.free(layout);
    const bindings = try self.key_map.write(gpa);
    defer gpa.free(bindings);
    const theme = try self.theme_settings.write(gpa);
    defer gpa.free(theme);
    const fonts = try self.font_settings.write(gpa);
    defer gpa.free(fonts);
    const symbols = try self.symbols.write(gpa);
    defer gpa.free(symbols);
    const recent = try self.projects.writeRecent(gpa);
    defer gpa.free(recent);
    const package_index = try self.packages.write(gpa);
    defer gpa.free(package_index);
    const terminal_settings = try self.terminals.profiles.write(gpa);
    defer gpa.free(terminal_settings);
    const acp_settings = try self.acp.profiles.write(gpa);
    defer gpa.free(acp_settings);
    const trusted = try self.trust.write(gpa);
    defer gpa.free(trusted);
    const maps = try self.user_path_maps.write(gpa);
    defer gpa.free(maps);
    const debugging = try self.user_debugging.writeAll(gpa);
    defer gpa.free(debugging);
    const renderer = try renderer_setting.write(gpa, self.renderer);
    defer gpa.free(renderer);
    const unusual = try unusual_setting.write(gpa, self.unusual_marking);
    defer gpa.free(unusual);
    const infer = try infer_setting.write(gpa, self.infer_parameters);
    defer gpa.free(infer);
    const full_dumps = try dump_setting.write(gpa, self.full_memory_crash_dumps);
    defer gpa.free(full_dumps);
    const session = try self.session.write(gpa);
    defer gpa.free(session);
    const place = try window_place_setting.write(gpa, self.window_place);
    defer gpa.free(place);
    return std.mem.concat(gpa, u8, &.{ layout, bindings, theme, fonts, symbols, recent, package_index, terminal_settings, acp_settings, trusted, maps, debugging, renderer, unusual, infer, full_dumps, session, place });
}

/// Writes the user's file for a change that is not to wait for the window
/// to close; where it cannot be written the status bar says so, and the
/// change is false.
pub fn saveUserFile(self: *Frame, arena: Allocator) Allocator.Error!bool {
    self.user_unsaved = true;
    if (self.io) |io| if (self.user_path) |path| {
        if (user_file.save(arena, io, self.documents.saver, path, try self.userText(arena))) self.user_unsaved = false else |_| {}
    };
    if (self.user_unsaved) self.setStatus("The change holds, but your settings file could not be written");
    return !self.user_unsaved;
}

/// Reads the trusted projects, the debugger's lists and the file path maps again from the
/// user's file, which may have been edited since; as they are while it cannot
/// be read, or does not have the last change. Whether the maps are the same.
pub fn rereadUserFile(self: *Frame) Allocator.Error!bool {
    if (self.user_unsaved) return true;
    const io = self.io orelse return true;
    var arena_state: std.heap.ArenaAllocator = .init(self.trust.gpa);
    defer arena_state.deinit();
    const text = try user_file.load(arena_state.allocator(), io, self.user_path orelse return true) orelse return true;
    try self.trust.read(text);
    try self.user_debugging.readAll(text);
    return self.user_path_maps.read(text);
}

/// What the lister and binding buttons read and change.
pub fn listerContext(self: *Frame) ui.commands.Lister.Context {
    return .{
        .bindings = .{ .key_map = &self.key_map, .specs = &commands.table, .rebind = &self.rebind },
        .main_font = self.fonts.main,
        .code_font = self.fonts.code,
        .availability = availability.of(self),
        .menu_bar_focused = self.panel_frame.menu_bar.focused,
    };
}

fn bottomBar(self: *Frame, s: *State, rect: Bounds) core.Error!void {
    _ = try s.pushTag("good_pop");
    defer _ = s.popTag();
    _ = try s.pushRect(rect);
    _ = try s.setNext(.child_layout_axis, .x);
    const box = try s.buildBoxFromString(flag.draw_background, "###bottom_bar");
    _ = s.popRect();
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.spacer(s.em(1, 1));
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try widgets.label(s, self.status);
    try trust_button.build(self, s);
    _ = try s.spacer(s.em(0.5, 1));
}
