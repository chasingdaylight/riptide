//! The demonstration screen of `riptide ui`: a top bar of menus, three
//! panels with tabs and splitters between them, and a status bar, built
//! with the core alone as the RAD Debugger builds its window.
//!
//! After the window frame of `rd_window_frame` (`src/raddbg/raddbg_core.c`:
//! its set-up, top bar, panel boundaries and panel tabs) and
//! `rd_menu_bar_button` and `rd_cmd_spec_button`
//! (`src/raddbg/raddbg_widgets.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Only the
//! look and the interaction are kept; the panels hold sample text.

const std = @import("std");
const core = @import("core/__root__.zig");
const widgets = @import("widgets/__root__.zig");
const font = @import("rstd").rgl.font.cache;

const Bounds = core.Bounds;
const Key = core.Key;
const PointF32 = core.PointF32;
const Signal = core.Signal;
const State = core.State;
const flag = core.box_flag;

const Demo = @This();

pub const main_font_path = "C:\\Windows\\Fonts\\segoeui.ttf";
pub const code_font_path = "C:\\Windows\\Fonts\\consola.ttf";

pub const Fonts = struct { main: font.Tag, code: font.Tag };

/// Where the panels are: the left one's share of the width, the top right
/// one's share of the right side's height.
pub const Split = struct { x: f32 = 0.3, y: f32 = 0.62 };

const Panel = struct { name: []const u8, tabs: []const []const u8 };
const panels = [_]Panel{
    .{ .name = "left", .tabs = &.{ "Files", "Symbols" } },
    .{ .name = "code", .tabs = &.{ "hello.zig", "hello.c" } },
    .{ .name = "output", .tabs = &.{ "Output", "Watch" } },
};

const Menu = struct { name: []const u8, items: []const []const u8 };
const menus = [_]Menu{
    .{ .name = "File", .items = &.{ "Open", "Save", "", "Exit" } },
    .{ .name = "Edit", .items = &.{ "Undo", "Redo", "", "Find" } },
    .{ .name = "View", .items = &.{ "Files", "Output", "Watch" } },
    .{ .name = "Help", .items = &.{"About RIPTIDE"} },
};

const panel_menu_items = [_][]const u8{ "Close tab", "Split panel", "", "Copy" };
const panel_menu_key_string = "###panel_menu";

fonts: Fonts,
/// In points at the window's DPI when the screen was first built.
font_size: f32 = 11,
last_dpi: f32 = 0,
split: Split = .{},
selected: [panels.len]usize = @splat(0),
/// What was last chosen, for the status bar.
status: []const u8 = "Ready",

/// Builds the frame's boxes between `beginBuild` and `endBuild`; `dpi` is
/// the window's now.
pub fn build(self: *Demo, ui: *State, dpi: f32) core.Error!void {
    // a new DPI scales the font size, as the reference keeps it in whole points
    if (self.last_dpi == 0) self.last_dpi = dpi;
    if (dpi != self.last_dpi) {
        self.font_size = std.math.clamp(@trunc(self.font_size * dpi / self.last_dpi), 6, 72);
        self.last_dpi = dpi;
    }
    const fs = self.font_size;
    _ = try ui.push(.font, self.fonts.main);
    _ = try ui.push(.font_size, fs);
    _ = try ui.push(.text_padding, @floor(fs * 0.3));
    _ = try ui.push(.pref_width, .px(@floor(fs * 20), 1));
    _ = try ui.push(.pref_height, .px(@floor(fs * 3), 1));
    _ = try ui.push(.blur_size, 10);
    _ = try ui.push(.text_raster_flags, .{ .smooth = true, .hinted = true });

    const window_rect = ui.input.client_rect;
    const window_dim = window_rect.size();
    const edge = fs * 0.2;
    const bar = @floor(fs * 3);
    const top_bar: Bounds = .{ .min = window_rect.min, .max = .{ .x = window_rect.max.x, .y = window_rect.min.y + bar } };
    const bottom_bar: Bounds = .{ .min = .{ .x = window_rect.min.x, .y = window_dim.y - bar }, .max = window_rect.max };
    const content = (Bounds{ .min = .{ .x = window_rect.min.x, .y = top_bar.max.y + edge * 1.5 }, .max = .{ .x = window_rect.max.x, .y = bottom_bar.min.y } }).pad(-edge);

    try self.topBar(ui, top_bar);
    try self.bottomBar(ui, bottom_bar);
    if (content.max.x > content.min.x and content.max.y > content.min.y) {
        try self.boundaries(ui, content);
        for (panels, 0..) |p, i| try self.panel(ui, p, i, self.panelRect(content, i));
    }
    try self.panelMenu(ui);
}

/// The top bar: the menu names, each opening its menu below it.
fn topBar(self: *Demo, ui: *State, rect: Bounds) core.Error!void {
    const fs = ui.top(.font_size);
    _ = try ui.setNext(.flags, flag.default_focus_nav | flag.disable_focus_overlay | flag.draw_drop_shadow);
    _ = try ui.pushTag("menu_bar");
    const pane = try widgets.paneBegin(ui, rect, "###top_bar");
    pane.corner_radii = @splat(0);
    _ = try ui.push(.pref_width, .pct(1, 0));
    _ = try ui.rowBegin();
    _ = ui.pop(.pref_width);
    {
        _ = try ui.spacer(ui.em(0.5, 1));
        _ = try ui.setNext(.flags, flag.draw_background);
        _ = try ui.setNext(.pref_width, .childrenSum(1));
        _ = try ui.rowBegin();
        _ = try ui.push(.pref_width, .textDim(20, 1));
        _ = try ui.pushTag("implicit");
        _ = try ui.push(.visual_margin_x, fs * 0.45);
        _ = try ui.push(.visual_margin_y, fs * 0.5);
        try ui.pushCornerRadius(fs * 0.5);
        var open: ?usize = null;
        for (menus, 0..) |m, i| if (ui.ctxMenuIsOpen(menuKey(m))) {
            open = i;
        };
        for (menus) |m| {
            const key = menuKey(m);
            if (!ui.ctxMenuIsOpen(key)) _ = try ui.setNextTag("weak");
            const box = try ui.buildBoxFromString(flag.draw_text | flag.draw_border | flag.draw_background | flag.clickable | flag.draw_hot_effects, m.name);
            const sig = ui.signalFromBox(box);
            const below: PointF32 = .{ .x = 0, .y = box.rect.max.y - box.rect.min.y };
            if (open != null) {
                if (sig.hovering() and !ui.ctxMenuIsOpen(key)) ui.ctxMenuOpen(key, box.key, below);
            } else if (sig.pressed()) {
                ui.ctxMenuOpen(key, box.key, below);
            }
        }
        ui.popCornerRadius();
        _ = ui.pop(.visual_margin_y);
        _ = ui.pop(.visual_margin_x);
        _ = ui.popTag();
        _ = ui.pop(.pref_width);
        _ = ui.rowEnd();
    }
    _ = ui.rowEnd();
    _ = widgets.paneEnd(ui);
    _ = ui.popTag();
    for (menus) |m| {
        const is_open = try ui.beginCtxMenu(menuKey(m));
        if (is_open) {
            _ = try ui.push(.pref_width, ui.em(50, 1));
            _ = try ui.pushTag("implicit");
            if (try commandButtons(ui, m.items)) |chosen| self.status = chosen;
            _ = ui.popTag();
            _ = ui.pop(.pref_width);
        }
        try ui.endCtxMenu();
    }
}

fn menuKey(m: Menu) Key {
    return .fromString(.zero, m.name);
}

/// A menu's commands, an empty name a divider; returns the one clicked,
/// closing the menu (`rd_cmd_list_menu_buttons`).
fn commandButtons(ui: *State, items: []const []const u8) core.Error!?[]const u8 {
    var chosen: ?[]const u8 = null;
    for (items) |name| {
        if (name.len == 0) {
            _ = try ui.pushTag("floating");
            defer _ = ui.popTag();
            try widgets.divider(ui, ui.em(1, 1));
            continue;
        }
        _ = try ui.setNext(.child_layout_axis, .x);
        const box = try ui.buildBoxFromPrint(flag.draw_border | flag.draw_background | flag.draw_hot_effects |
            flag.draw_active_effects | flag.clickable, "###cmd_{s}", .{name});
        _ = try ui.push(.parent, box);
        _ = try ui.push(.pref_height, .pct(1, 0));
        _ = try ui.spacer(ui.em(1, 1));
        _ = try ui.setNext(.pref_width, .textDim(10, 1));
        _ = try widgets.label(ui, name);
        _ = ui.pop(.pref_height);
        _ = ui.pop(.parent);
        if (ui.signalFromBox(box).clicked()) {
            chosen = name;
            ui.ctxMenuClose();
        }
    }
    return chosen;
}

fn bottomBar(self: *Demo, ui: *State, rect: Bounds) core.Error!void {
    _ = try ui.pushTag("good_pop");
    defer _ = ui.popTag();
    _ = try ui.pushRect(rect);
    _ = try ui.setNext(.child_layout_axis, .x);
    const box = try ui.buildBoxFromString(flag.draw_background, "###bottom_bar");
    _ = ui.popRect();
    _ = try ui.push(.parent, box);
    defer _ = ui.pop(.parent);
    _ = try ui.spacer(ui.em(1, 1));
    _ = try ui.setNext(.pref_width, .textDim(10, 1));
    _ = try ui.setNext(.pref_height, .pct(1, 0));
    _ = try widgets.label(ui, self.status);
}

/// Panel `i`'s rectangle in `content`: the left one, then the right
/// side's top and bottom, with the reference's gap between them.
fn panelRect(self: *const Demo, content: Bounds, i: usize) Bounds {
    const d = content.size();
    const x = content.min.x + d.x * self.split.x;
    const y = content.min.y + d.y * self.split.y;
    const r: Bounds = switch (i) {
        0 => .{ .min = content.min, .max = .{ .x = x, .y = content.max.y } },
        1 => .{ .min = .{ .x = x, .y = content.min.y }, .max = .{ .x = content.max.x, .y = y } },
        else => .{ .min = .{ .x = x, .y = y }, .max = content.max },
    };
    const p = r.pad(@floor(-self.font_size * 0.25));
    return .{ .min = .{ .x = @round(p.min.x), .y = @round(p.min.y) }, .max = .{ .x = @round(p.max.x), .y = @round(p.max.y) } };
}

/// The two splitters: between the left panel and the right side, and
/// between the right side's panels.
fn boundaries(self: *Demo, ui: *State, content: Bounds) core.Error!void {
    const third = ui.top(.font_size) / 3;
    const d = content.size();
    const x = content.min.x + d.x * self.split.x;
    const right: Bounds = .{ .min = .{ .x = x, .y = content.min.y }, .max = content.max };
    const y = content.min.y + d.y * self.split.y;
    try boundary(ui, "###split_x", .x, .{ .min = .{ .x = x - third, .y = content.min.y }, .max = .{ .x = x + third, .y = content.max.y } }, d.x, &self.split.x);
    try boundary(ui, "###split_y", .y, .{ .min = .{ .x = right.min.x, .y = y - third }, .max = .{ .x = right.max.x, .y = y + third } }, d.y, &self.split.y);
}

/// A splitter along `axis` moving the share `pct` of `total` pixels, no
/// side under 50 pixels; a double click shares evenly.
fn boundary(ui: *State, string: []const u8, axis: core.Axis2, rect: Bounds, total: f32, pct: *f32) core.Error!void {
    _ = try ui.pushRect(rect);
    defer _ = ui.popRect();
    _ = try ui.setNext(.hover_cursor, if (axis == .x) .left_right else .up_down);
    const sig = ui.signalFromBox(try ui.buildBoxFromString(flag.clickable, string));
    if (sig.doubleClicked()) {
        ui.killAction();
        pct.* = 0.5;
    } else if (sig.pressed()) {
        try ui.storeDragData(std.mem.asBytes(pct));
    } else if (sig.dragging()) {
        const before = std.mem.bytesToValue(f32, try ui.dragData(@sizeOf(f32)));
        const delta = core.axisComponent(ui.dragDelta(), axis);
        const min_px = @max(before * total + delta, 50);
        const max_px = @max(total - min_px, 50);
        pct.* = (total - max_px) / total;
    }
}

/// A panel: its tab bar and, below it, its selected tab's contents.
fn panel(self: *Demo, ui: *State, p: Panel, i: usize, rect: Bounds) core.Error!void {
    const fs = ui.top(.font_size);
    const tab_height = @floor(fs * 3);
    const tab_bar: Bounds = .{ .min = rect.min, .max = .{ .x = rect.max.x, .y = rect.min.y + tab_height } };
    const content: Bounds = .{ .min = .{ .x = rect.min.x, .y = tab_bar.max.y }, .max = rect.max };

    try ui.pushCornerRadius(0);
    _ = try ui.pushRect(tab_bar);
    const bar = try ui.buildBoxFromPrint(flag.clip | flag.allow_overflow_y | flag.clickable, "tab_bar_{s}", .{p.name});
    _ = ui.popRect();
    ui.popCornerRadius();
    {
        _ = try ui.push(.parent, bar);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_height, .pct(1, 0));
        defer _ = ui.pop(.pref_height);
        _ = try ui.pushTag("tab");
        defer _ = ui.popTag();
        _ = try ui.spacer(ui.em(0.5, 1));
        const radius = fs * 0.6;
        _ = try ui.push(.corner_radius_00, radius);
        _ = try ui.push(.corner_radius_10, radius);
        defer _ = ui.pop(.corner_radius_00);
        defer _ = ui.pop(.corner_radius_10);
        for (p.tabs, 0..) |name, t| {
            const selected = self.selected[i] == t;
            if (t > 0) _ = try ui.spacer(.px(@floor(fs * 0.4), 1));
            _ = try ui.setNext(.child_layout_axis, .y);
            _ = try ui.setNext(.pref_width, .childrenSum(1));
            const column = try ui.buildBoxFromPrint(0, "tab_column_{s}_{d}", .{ p.name, t });
            _ = try ui.push(.parent, column);
            defer _ = ui.pop(.parent);
            if (!selected) _ = try ui.pushTag("inactive");
            defer if (!selected) {
                _ = ui.popTag();
            };
            _ = try ui.setNext(.pref_width, .px(0, 0));
            _ = try ui.spacer(.px(1, 1));
            // the reference's half-em spacer and label, as the tab's own text
            _ = try ui.setNext(.text_padding, @floor(fs * 0.3) + fs * 0.5);
            _ = try ui.setNext(.pref_width, .textDim(fs * 0.5, 1));
            _ = try ui.setNext(.pref_height, .px(tab_height - 1, 1));
            const tab = try ui.buildBoxFromPrint(flag.draw_hot_effects | flag.draw_background | flag.draw_border |
                (if (selected) flag.draw_drop_shadow else 0) | flag.clickable | flag.draw_text, "{s}##tab_{s}", .{ name, p.name });
            const sig = ui.signalFromBox(tab);
            if (sig.pressed()) self.selected[i] = t;
            if (sig.rightClicked()) openPanelMenu(ui, tab);
        }
    }

    _ = try ui.pushRect(content);
    _ = try ui.setNext(.child_layout_axis, .y);
    try ui.pushCornerRadius(0);
    const box = try ui.buildBoxFromPrint(flag.mouse_clickable | flag.clip | flag.draw_border | flag.disable_focus_overlay | flag.draw_background, "panel_box_{s}", .{p.name});
    ui.popCornerRadius();
    _ = ui.popRect();
    {
        _ = try ui.push(.parent, box);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_width, .pct(1, 0));
        defer _ = ui.pop(.pref_width);
        _ = try ui.push(.pref_height, ui.em(2.2, 1));
        defer _ = ui.pop(.pref_height);
        _ = try ui.spacer(ui.em(0.5, 1));
        try self.tabContents(ui, i);
    }
    const sig = ui.signalFromBox(box);
    if (sig.rightClicked()) openPanelMenu(ui, box);
}

fn openPanelMenu(ui: *State, anchor: *core.Box) void {
    ui.ctxMenuOpen(.fromString(.zero, panel_menu_key_string), anchor.key, ui.mouse.sub(anchor.rect.min));
}

fn panelMenu(self: *Demo, ui: *State) core.Error!void {
    if (try ui.beginCtxMenu(.fromString(.zero, panel_menu_key_string))) {
        _ = try ui.push(.pref_width, ui.em(50, 1));
        _ = try ui.pushTag("implicit");
        if (try commandButtons(ui, &panel_menu_items)) |chosen| self.status = chosen;
        _ = ui.popTag();
        _ = ui.pop(.pref_width);
    }
    try ui.endCtxMenu();
}

const files = [_][]const u8{ "hello.zig", "hello.c", "hello.form.zig", "build.zig" };
const symbols = [_][]const u8{ "main", "WinMain", "wndProc", "onClick" };
const actions = [_][2][]const u8{
    .{ "Build", "Builds the hello example" },
    .{ "Run", "Runs the hello example" },
    .{ "Clear", "Clears the output" },
};
const c_lines = [_][]const u8{
    "#include <windows.h>",
    "",
    "int main(void) {",
    "    return 0;",
    "}",
};
const zig_lines = [_][]const u8{
    "const std = @import(\"std\");",
    "",
    "pub fn main() void {",
    "    std.debug.print(\"hello\\n\", .{});",
    "}",
};

/// Sample contents of panel `i`'s selected tab.
fn tabContents(self: *Demo, ui: *State, i: usize) core.Error!void {
    switch (i) {
        0 => for (if (self.selected[0] == 0) &files else &symbols) |name| {
            _ = try ui.setNext(.text_padding, ui.top(.font_size));
            _ = try widgets.label(ui, name);
        },
        1 => {
            _ = try ui.push(.font, self.fonts.code);
            defer _ = ui.pop(.font);
            for (if (self.selected[1] == 0) &zig_lines else &c_lines) |line| {
                _ = try ui.setNext(.text_padding, ui.top(.font_size));
                _ = try widgets.label(ui, line);
            }
        },
        else => if (self.selected[2] == 1) {
            _ = try ui.setNext(.text_padding, ui.top(.font_size));
            _ = try ui.setNextTag("weak");
            _ = try widgets.label(ui, "No watches");
        } else {
            _ = try ui.setNext(.child_layout_axis, .x);
            _ = try ui.setNext(.pref_height, ui.em(3, 1));
            _ = try ui.rowBegin();
            _ = try ui.push(.pref_width, .textDim(20, 1));
            for (actions) |a| {
                _ = try ui.spacer(ui.em(0.5, 1));
                const sig = try widgets.button(ui, a[0]);
                if (sig.clicked()) self.status = a[0];
                if (sig.hovering()) {
                    try ui.tooltipBegin();
                    _ = try widgets.label(ui, a[1]);
                    try ui.tooltipEnd();
                }
            }
            _ = ui.pop(.pref_width);
            _ = ui.rowEnd();
            _ = try ui.setNext(.text_padding, ui.top(.font_size));
            _ = try widgets.label(ui, self.status);
        },
    }
}
