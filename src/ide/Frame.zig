//! The window frame of `riptide ui`: a top bar of menus, the panels of its
//! panel tree, and a status bar, built as the RAD Debugger builds its
//! window.
//!
//! After `rd_window_frame` (`src/raddbg/raddbg_core.c`: its set-up, its
//! top-level rectangles, top bar and bottom bar) and `rd_menu_bar_button`
//! and `rd_cmd_spec_button` (`src/raddbg/raddbg_widgets.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! Its menus hold samples and the panel commands.

const std = @import("std");
const default_layout = @import("default_layout.zig");
const ui = @import("../ui/__root__.zig");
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

const Menu = struct { name: []const u8, items: []const []const u8 = &.{}, kind: enum { sample, views, panel } = .sample };
const menus = [_]Menu{
    .{ .name = "File", .items = &.{ "Open", "Save", "", "Exit" } },
    .{ .name = "Edit", .items = &.{ "Undo", "Redo", "", "Find" } },
    .{ .name = "View", .kind = .views },
    .{ .name = "Panel", .kind = .panel },
    .{ .name = "Help", .items = &.{"About RIPTIDE"} },
};

fonts: Fonts,
/// In points at the window's DPI when the screen was first built.
font_size: f32 = 11,
last_dpi: f32 = 0,
tree: *panels.Tree,
panel_frame: panels.Frame,
/// What was last chosen, for the status bar.
status: []const u8 = "Ready",

/// The frame with the panels of `layout`, config text, or the default
/// layout without one or when it has no panels. `self` must not move
/// afterward: the views are given it.
pub fn init(self: *Frame, gpa: Allocator, fonts: Fonts, layout: ?[]const u8) Allocator.Error!void {
    const tree = try gpa.create(panels.Tree);
    errdefer gpa.destroy(tree);
    tree.* = if (layout) |text| panels.config.read(gpa, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoPanels => try default_layout.build(gpa),
    } else try default_layout.build(gpa);
    self.* = .{ .fonts = fonts, .tree = tree, .panel_frame = .init(gpa, tree, &views.rules) };
    self.panel_frame.user = self;
}

pub fn deinit(self: *Frame) void {
    const gpa = self.panel_frame.gpa;
    self.panel_frame.deinit();
    self.tree.deinit();
    gpa.destroy(self.tree);
}

/// Builds the frame's boxes between `beginBuild` and `endBuild`, and runs
/// the commands they asked for; `dpi` is the window's now.
pub fn build(self: *Frame, s: *State, dpi: f32) core.Error!void {
    // a new DPI scales the font size, as the reference keeps it in whole points
    if (self.last_dpi == 0) self.last_dpi = dpi;
    if (dpi != self.last_dpi) {
        self.font_size = std.math.clamp(@trunc(self.font_size * dpi / self.last_dpi), 6, 72);
        self.last_dpi = dpi;
    }
    const fs = self.font_size;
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

    try self.topBar(s, top_bar);
    try self.bottomBar(s, bottom_bar);
    try self.panel_frame.build(s, content);
    try self.panel_frame.applyCommands();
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

/// A menu's buttons: samples that show in the status bar, the views that
/// open in a new tab of the focused panel, or the panel commands.
fn menuContents(self: *Frame, s: *State, m: Menu) core.Error!void {
    switch (m.kind) {
        .sample => if (try panels.menus.buttons(s, m.items)) |i| {
            self.status = m.items[i];
        },
        .views => {
            const titles = try s.buildArena().alloc([]const u8, views.rules.len);
            for (views.rules, titles) |r, *t| t.* = r.title;
            if (try panels.menus.buttons(s, titles)) |i| {
                try self.panel_frame.push(.{ .open_tab = .{ .panel = self.tree.focused.id, .view = views.rules[i].name } });
                self.status = views.rules[i].title;
            }
        },
        .panel => if (try panels.menus.specButtons(&self.panel_frame, s, &panels.commands.panel_specs)) |c| {
            try self.panel_frame.push(c);
        },
    }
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
