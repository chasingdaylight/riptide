//! The window frame of `riptide ui`: a top bar of menus, the panels of its
//! panel tree, and a status bar, built as the RAD Debugger builds its
//! window.
//!
//! After `rd_window_frame` (`src/raddbg/raddbg_core.c`: its set-up, its
//! top-level rectangles, top bar and bottom bar) and `rd_menu_bar_button`
//! and `rd_cmd_spec_button` (`src/raddbg/raddbg_widgets.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! Its menus hold the commands of `commands.zig`.

const std = @import("std");
const commands = @import("commands.zig");
const default_bindings = @import("default_bindings.zig");
const default_layout = @import("default_layout.zig");
const designer_view = @import("designer_view.zig");
const designs_mod = @import("designs.zig");
const documents_mod = @import("documents.zig");
const form_files = @import("../code/files.zig");
const Design = @import("../designer/Design.zig");
const files_view = @import("files_view.zig");
const help_menu = @import("help_menu.zig");
const properties_view = @import("properties_view.zig");
const query_bar = @import("query_bar.zig");
const ui = @import("../ui/__root__.zig");
const text_view = @import("text_view.zig");
const toolbox_view = @import("toolbox_view.zig");
const views = @import("views.zig");
const font = @import("rstd").rgl.font.cache;

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Key = core.Key;
const PointF32 = core.PointF32;
const State = core.State;
const core = ui.core;
const flag = core.box_flag;
const panels = ui.panels;
const widgets = ui.widgets;

const Frame = @This();

pub const main_font_path = "C:\\Windows\\Fonts\\segoeui.ttf";
pub const code_font_path = "C:\\Windows\\Fonts\\consola.ttf";

pub const Fonts = struct { main: font.Tag, code: font.Tag };

/// A menu of commands, or one built by `custom`.
const Menu = struct {
    name: []const u8,
    items: []const []const u8 = &.{},
    custom: ?*const fn (*Frame, *State) core.Error!void = null,
};
const menus = [_]Menu{
    .{ .name = "File", .items = &commands.file_menu },
    .{ .name = "Window", .items = &commands.window_menu },
    .{ .name = "Panel", .items = &ui.panels.commands.panel_menu },
    .{ .name = "View", .items = &commands.view_menu },
    .{ .name = "Help", .custom = help_menu.build },
};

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
/// The files open.
documents: documents_mod.Documents,
/// The forms open.
designs: designs_mod.Designs,
/// Where the designer views showed their forms in the last build, for the
/// window to place the forms' surfaces there.
placements: std.ArrayList(Placement) = .empty,
/// The folder the Files view shows.
browser: files_view.Browser,
/// The panel that last showed a text or designer tab with the focus, by ID.
last_text_panel: panels.Panel.Id = 0,
/// The designer tab that last had the focus, by ID.
last_design_tab: panels.Panel.Id = 0,
/// Set by `exit`; the window closes.
exit_requested: bool = false,
/// The command last run that is listed, or what it said, for the status bar.
status: []const u8 = "Ready",
status_buf: [512]u8 = undefined,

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
    self.* = .{
        .fonts = fonts,
        .tree = tree,
        .panel_frame = undefined,
        .queue = .init(gpa),
        .key_map = key_map,
        .documents = .init(gpa),
        .designs = .init(gpa),
        .browser = .init(gpa),
    };
    self.panel_frame = .init(gpa, tree, &views.rules, &self.queue, &commands.table);
    self.panel_frame.user = self;
    self.panel_frame.bindings = self.listerContext().bindings;
}

pub fn deinit(self: *Frame) void {
    const gpa = self.panel_frame.gpa;
    self.browser.deinit();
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

    // first, as the reference builds its floating views, so it takes the events first
    if (try self.lister.build(s, self.listerContext(), content, window_rect)) |name| try self.panel_frame.pushRun(name);
    if (self.lister.open) self.text_edit_mode = true;
    self.panel_frame.query_open = self.lister.open;
    try self.topBar(s, top_bar);
    try self.bottomBar(s, bottom_bar);
    try self.panel_frame.build(s, content);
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
    try self.rebind.consume(&self.key_map, &raw);
    try ui.commands.dispatch.consume(&self.queue, &self.key_map, &raw, panels.commands.regsFromTree(self.tree), hotkeys);
    try self.runCommands(events, arena);
}

/// Runs the commands queued, in order, those they queue included (the
/// command loop of `rd_frame`); those that make events push them to
/// `events`, in `arena`.
pub fn runCommands(self: *Frame, events: *core.EventList, arena: Allocator) Allocator.Error!void {
    while (self.queue.next()) |c| {
        if (try ui.commands.controls.run(events, arena, c)) continue;
        if (ui.commands.Spec.fromName(&commands.table, c.name)) |spec| if (spec.list_in_ui) {
            self.status = spec.display_name;
        };
        if (self.lister.run(c)) continue;
        if (try self.panel_frame.run(c)) continue;
        if (std.mem.eql(u8, c.name, @tagName(panels.commands.Kind.reset_to_default_panels))) {
            self.panel_frame.resetTree(try default_layout.build(self.panel_frame.gpa));
            continue;
        }
        switch (std.meta.stringToEnum(commands.Kind, c.name) orelse continue) {
            .exit => self.exit_requested = true,
            .open => if (c.regs.string.len != 0) try self.openFile(c.regs.string) else try self.openQuery(c.regs.tab),
            .search, .search_backwards, .replace, .goto_line => if (self.textTab(c.regs.tab)) |t| {
                const q = &(try self.panel_frame.states.get(text_view.TabState, t.id)).query;
                const kind = std.meta.stringToEnum(query_bar.Kind, c.name) orelse continue;
                q.begin(kind, switch (kind) {
                    .search, .search_backwards => q.needle(),
                    .replace => q.with(),
                    .goto_line, .open => "",
                });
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
                self.documents.save(io, d) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.InvalidUtf8 => self.status = "Not saved: the text is not valid UTF-8 for a UTF-16 file",
                    error.CannotWrite => self.status = "Not saved: the file could not be written",
                };
            } else if (self.commandDesign(c.regs.tab)) |d| {
                const io = self.io orelse continue;
                if (d.busy) continue;
                if (try d.save(io, arena)) |why| self.setStatus(why);
            },
            .undo, .redo => if (self.textTab(c.regs.tab)) |t| {
                const d = self.documents.find(t.expr) orelse continue;
                const done = if (std.mem.eql(u8, c.name, "undo")) try d.buf.undo() else try d.buf.redo();
                if (done) (try self.panel_frame.states.get(text_view.TabState, t.id)).ed.contain_cursor = true;
            } else if (self.commandDesign(c.regs.tab)) |d| {
                if (d.busy) continue;
                const done = if (std.mem.eql(u8, c.name, "undo")) try d.session.undo() else try d.session.redo();
                if (done) d.changed();
            },
            .inc_view_font_size, .dec_view_font_size => if (self.textTab(c.regs.tab)) |t| {
                const st = try self.panel_frame.states.get(text_view.TabState, t.id);
                const now = if (st.font_size == 0) self.font_size else st.font_size;
                const step: f32 = if (std.mem.eql(u8, c.name, "inc_view_font_size")) 1 else -1;
                st.font_size = std.math.clamp(now + step, 6, 72);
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
}

/// The text tab `id`, if it is one.
fn textTab(self: *Frame, id: panels.Panel.Id) ?*panels.Tab {
    const t = self.tree.tabFromId(id) orelse return null;
    return if (std.mem.eql(u8, t.view, text_view.name)) t else null;
}

/// The form of the designer tab `id`, if it is one and shows a form.
fn designOfTab(self: *Frame, id: panels.Panel.Id) ?*Design {
    const t = self.tree.tabFromId(id) orelse return null;
    if (!std.mem.eql(u8, t.view, designer_view.name)) return null;
    const entry = self.designs.find(t.expr) orelse return null;
    return entry.design();
}

/// The form a command run in tab `id` acts on: a designer tab's, or for the
/// toolbox and the properties, the form they show.
fn commandDesign(self: *Frame, id: panels.Panel.Id) ?*Design {
    if (self.designOfTab(id)) |d| return d;
    const t = self.tree.tabFromId(id) orelse return null;
    const shows_target = std.mem.eql(u8, t.view, toolbox_view.name) or std.mem.eql(u8, t.view, properties_view.name);
    return if (shows_target) self.targetDesign() else null;
}

/// The form of the designer tab that last had the focus, which the toolbox
/// and the properties act on, while it is open.
pub fn targetDesign(self: *Frame) ?*Design {
    return self.designOfTab(self.last_design_tab);
}

/// Shows `text` in the status bar, cut to fit its buffer.
pub fn setStatus(self: *Frame, text: []const u8) void {
    var n = @min(text.len, self.status_buf.len);
    // not within a character
    while (n < text.len and n > 0 and text[n] & 0xc0 == 0x80) n -= 1;
    @memcpy(self.status_buf[0..n], text[0..n]);
    self.status = self.status_buf[0..n];
}

/// Opens the query for a path in the text tab `id`, or in a new text tab
/// that shows no file, starting at the Files view's folder.
fn openQuery(self: *Frame, id: panels.Panel.Id) Allocator.Error!void {
    const tab = self.textTab(id) orelse t: {
        const panel = self.textPanel();
        const t = try self.tree.openTab(panel, text_view.name);
        self.tree.focusPanel(panel);
        break :t t;
    };
    const q = &(try self.panel_frame.states.get(text_view.TabState, tab.id)).query;
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = self.browser.dir;
    const start = if (dir.len == 0) "" else std.mem.print(&buf, "{s}{s}", .{ dir, std.Io.Dir.path.sep_str }) catch dir;
    q.begin(.open, start);
}

/// Shows the file `path`, a form's in a designer tab and any other in a
/// text tab: the tab that shows it if one does, in either view, the
/// focused tab of its view if that shows no file, or a new one in the
/// panel that last showed a file, or the largest. A form's file that gave
/// no form is read again.
pub fn openFile(self: *Frame, path: []const u8) Allocator.Error!void {
    if (path.len == 0) return;
    const is_form = form_files.isFormFile(path);
    if (is_form) if (self.designs.find(path)) |e| self.designs.retry(e);
    var it: ?*panels.Panel = self.tree.root;
    while (it) |p| : (it = p.nextPre(self.tree.root)) for (p.tabs.items) |t| {
        if (self.showsFile(t, path)) {
            self.tree.focusTab(p, t);
            self.tree.focusPanel(p);
            return;
        }
    };
    const view = if (is_form) designer_view.name else text_view.name;
    if (self.tree.focused.selected_tab) |t| if (std.mem.eql(u8, t.view, view) and t.expr.len == 0) {
        try self.tree.setTabExpr(t, path);
        return;
    };
    const panel = self.textPanel();
    const tab = try self.tree.openTab(panel, view);
    try self.tree.setTabExpr(tab, path);
    self.tree.focusPanel(panel);
}

/// Whether the text or designer tab `t` shows the file `path`, the
/// designer by any of its form's files.
fn showsFile(self: *Frame, t: *const panels.Tab, path: []const u8) bool {
    if (t.expr.len == 0) return false;
    const text = std.mem.eql(u8, t.view, text_view.name);
    if (!text and !std.mem.eql(u8, t.view, designer_view.name)) return false;
    if (std.mem.eql(u8, t.expr, path)) return true;
    const entry = self.designs.find(t.expr) orelse return false;
    return entry.hasFile(path);
}

/// The panel a new text or designer tab goes to: the one that last showed
/// a file, or the largest.
fn textPanel(self: *Frame) *panels.Panel {
    var largest: *panels.Panel = self.tree.root.firstLeaf();
    var largest_share: f32 = 0;
    var text_panel: ?*panels.Panel = null;
    var it: ?*panels.Panel = self.tree.root;
    while (it) |p| : (it = p.nextPre(self.tree.root)) {
        if (!p.isLeaf()) continue;
        for (p.tabs.items) |t| if (std.mem.eql(u8, t.view, text_view.name) or std.mem.eql(u8, t.view, designer_view.name)) {
            if (text_panel == null or p.id == self.last_text_panel) text_panel = p;
        };
        var share: f32 = 1;
        var q: ?*panels.Panel = p;
        while (q) |n| : (q = n.parent) share *= n.pct_of_parent;
        if (share > largest_share) {
            largest = p;
            largest_share = share;
        }
    }
    return text_panel orelse largest;
}

/// The user file's config text: the layout, then the key bindings.
pub fn userText(self: *const Frame, gpa: Allocator) Allocator.Error![]u8 {
    const layout = try panels.config.write(gpa, self.tree);
    defer gpa.free(layout);
    const bindings = try self.key_map.write(gpa);
    defer gpa.free(bindings);
    return std.mem.concat(gpa, u8, &.{ layout, bindings });
}

/// What the lister and binding buttons read and change.
pub fn listerContext(self: *Frame) ui.commands.Lister.Context {
    return .{
        .bindings = .{ .key_map = &self.key_map, .specs = &commands.table, .rebind = &self.rebind },
        .main_font = self.fonts.main,
        .code_font = self.fonts.code,
    };
}

/// The top bar: the menu names, each opening its menu below it.
fn topBar(self: *Frame, s: *State, rect: Bounds) core.Error!void {
    const fs = s.top(.font_size);
    _ = try s.setNext(.flags, flag.default_focus_nav | flag.disable_focus_overlay | flag.draw_drop_shadow);
    _ = try s.pushTag("menu_bar");
    const pane = try widgets.paneBegin(s, rect, "###top_bar");
    pane.corner_radii = @splat(0);
    _ = try s.push(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    _ = s.pop(.pref_width);
    {
        _ = try s.spacer(s.em(0.5, 1));
        _ = try s.setNext(.flags, flag.draw_background);
        _ = try s.setNext(.pref_width, .childrenSum(1));
        _ = try s.rowBegin();
        _ = try s.push(.pref_width, .textDim(20, 1));
        _ = try s.pushTag("implicit");
        _ = try s.push(.visual_margin_x, fs * 0.45);
        _ = try s.push(.visual_margin_y, fs * 0.5);
        try s.pushCornerRadius(fs * 0.5);
        var open: ?usize = null;
        for (menus, 0..) |m, i| if (s.ctxMenuIsOpen(menuKey(m))) {
            open = i;
        };
        for (menus) |m| {
            const key = menuKey(m);
            if (!s.ctxMenuIsOpen(key)) _ = try s.setNextTag("weak");
            const box = try s.buildBoxFromString(flag.draw_text | flag.draw_border | flag.draw_background | flag.clickable | flag.draw_hot_effects, m.name);
            const sig = s.signalFromBox(box);
            const below: PointF32 = .{ .x = 0, .y = box.rect.max.y - box.rect.min.y };
            if (open != null) {
                if (sig.hovering() and !s.ctxMenuIsOpen(key)) s.ctxMenuOpen(key, box.key, below);
            } else if (sig.pressed()) {
                s.ctxMenuOpen(key, box.key, below);
            }
        }
        s.popCornerRadius();
        _ = s.pop(.visual_margin_y);
        _ = s.pop(.visual_margin_x);
        _ = s.popTag();
        _ = s.pop(.pref_width);
        _ = s.rowEnd();
    }
    _ = s.rowEnd();
    _ = widgets.paneEnd(s);
    _ = s.popTag();
    for (menus) |m| {
        const is_open = try s.beginCtxMenu(menuKey(m));
        if (is_open) {
            _ = try s.push(.pref_width, s.em(50, 1));
            _ = try s.pushTag("implicit");
            try self.menuContents(s, m);
            _ = s.popTag();
            _ = s.pop(.pref_width);
        }
        try s.endCtxMenu();
    }
}

fn menuKey(m: Menu) Key {
    return .fromString(.zero, m.name);
}

/// A menu's buttons, its commands.
fn menuContents(self: *Frame, s: *State, m: Menu) core.Error!void {
    if (m.custom) |build_menu| return build_menu(self, s);
    try panels.menus.cmdListButtons(&self.panel_frame, s, m.items);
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
    _ = try s.setNext(.pref_width, .textDim(10, 1));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try widgets.label(s, self.status);
}
