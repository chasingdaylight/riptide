//! A user's theme as config text: a top-level `theme` that names a preset,
//! and top-level `theme_color`s of the user's own, which come before the
//! preset's patterns and so win over theirs. With neither, the theme is
//! the default preset. A name that is no preset's names a theme file, whose
//! text the caller reads (from the themes folder beside the user file).
//! A project's settings file has a theme and colors of its own, which a
//! window builds on before the user's (`buildWindow`).
//!
//! After "compute window's theme" of `rd_window_frame`,
//! `rd_theme_tree_from_name`, the cases of `RD_CmdKind_AddThemeColor`,
//! `ForkTheme` and `SaveTheme` in `rd_frame`, and the `theme` and
//! `theme_colors` settings of the user's and the project's schemas, and
//! `use_project_theme` of the window's (`src/raddbg/
//! raddbg_core.c`, `raddbg.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const core = @import("../core/__root__.zig");
const patterns = @import("patterns.zig");
const presets = @import("presets.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const node = Node.new;

const Settings = @This();

/// A color of the user's own: its tags and its value, as written.
pub const Color = struct { tags: []const u8, value: []const u8 };

gpa: Allocator,
/// The `theme`'s name, the settings'; empty when the user names none.
theme: []const u8 = "",
/// The strings are the settings'.
colors: std.ArrayList(Color) = .empty,
/// The window's `use_project_theme`, kept in the user's file: whether the
/// project's theme, when it names one, is the window's; on when unset.
use_project_theme: ?bool = null,

pub fn init(gpa: Allocator) Settings {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *Settings) void {
    self.gpa.free(self.theme);
    for (self.colors.items) |c| {
        self.gpa.free(c.tags);
        self.gpa.free(c.value);
    }
    self.colors.deinit(self.gpa);
}

/// The settings of `text`: its first top-level `theme` and every top-level
/// `theme_color`, in order; the rest is passed over.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Settings {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    var self: Settings = .init(gpa);
    errdefer self.deinit();
    if (parsed.root.childFromString("theme")) |t| if (t.first) |name| {
        try self.setTheme(try metadesk.escape.raw(arena, name.string));
    };
    if (parsed.root.childFromString("use_project_theme")) |u| if (u.first) |v| {
        self.use_project_theme = !(std.mem.eql(u8, v.string, "0") or std.mem.eql(u8, v.string, "false"));
    };
    var it = parsed.root.first;
    while (it) |c| : (it = c.next) {
        if (!std.mem.eql(u8, c.string, "theme_color")) continue;
        try self.addColor(try raw(arena, c, "tags"), try raw(arena, c, "value"));
    }
    return self;
}

fn raw(arena: Allocator, n: *const Node, name: []const u8) Allocator.Error![]const u8 {
    const c = n.childFromString(name) orelse return "";
    const v = c.first orelse return "";
    return metadesk.escape.raw(arena, v.string);
}

/// Names the preset or theme file `name` the user's theme.
pub fn setTheme(self: *Settings, name: []const u8) Allocator.Error!void {
    const owned = try self.gpa.dupe(u8, name);
    self.gpa.free(self.theme);
    self.theme = owned;
}

/// Adds a color of the user's own, after the others.
pub fn addColor(self: *Settings, tags: []const u8, value: []const u8) Allocator.Error!void {
    const t = try self.gpa.dupe(u8, tags);
    errdefer self.gpa.free(t);
    const v = try self.gpa.dupe(u8, value);
    errdefer self.gpa.free(v);
    try self.colors.append(self.gpa, .{ .tags = t, .value = v });
}

/// Sets the color at `index` to `tags` and `value`.
pub fn setColor(self: *Settings, index: usize, tags: []const u8, value: []const u8) Allocator.Error!void {
    const t = try self.gpa.dupe(u8, tags);
    errdefer self.gpa.free(t);
    const v = try self.gpa.dupe(u8, value);
    const c = &self.colors.items[index];
    self.gpa.free(c.tags);
    self.gpa.free(c.value);
    c.* = .{ .tags = t, .value = v };
}

/// Takes the color at `index` out.
pub fn removeColor(self: *Settings, index: usize) void {
    const c = self.colors.orderedRemove(index);
    self.gpa.free(c.tags);
    self.gpa.free(c.value);
}

fn clearColors(self: *Settings) void {
    while (self.colors.items.len != 0) self.removeColor(self.colors.items.len - 1);
}

/// Whether `theme` names a file rather than a preset.
pub fn namesFile(self: *const Settings) bool {
    return self.theme.len != 0 and presets.fromDisplayName(self.theme) == null;
}

/// The theme's own text: its preset's, or `file`, the text of the theme
/// file it names (null when there is none); null for no theme.
fn themeText(self: *const Settings, file: ?[]const u8) ?[]const u8 {
    if (presets.fromDisplayName(self.theme)) |p| return p.cfg;
    return if (self.theme.len == 0) null else file;
}

/// The theme, in `arena`: the user's colors, then the theme's, from its
/// preset or from `file`, the text of the theme file it names; the
/// default preset when there are neither.
pub fn build(self: *const Settings, arena: Allocator, file: ?[]const u8) Allocator.Error!core.Theme {
    return buildWindow(arena, self, null, file);
}

/// Whose theme a window takes: the project's when the user's
/// `use_project_theme` is on and the project names one, else the user's.
pub fn chosen(user: *const Settings, project: ?*const Settings) *const Settings {
    const p = project orelse return user;
    return if ((user.use_project_theme orelse true) and p.theme.len != 0) p else user;
}

/// The window's theme, in `arena`: the project's colors, then the user's,
/// which the earlier win over, then the theme `chosen` names, with `file`
/// as for `build`; the default preset when it names none and has no
/// colors of its own, as the user's theme row shows.
pub fn buildWindow(arena: Allocator, user: *const Settings, project: ?*const Settings, file: ?[]const u8) Allocator.Error!core.Theme {
    var out: std.ArrayList(core.ThemePattern) = .empty;
    for ([_]?*const Settings{ project, user }) |layer| if (layer) |l| for (l.colors.items) |c| {
        try out.append(arena, try patterns.of(arena, try arena.dupe(u8, c.tags), c.value));
    };
    const c = chosen(user, project);
    const text = c.themeText(file) orelse if (c.colors.items.len == 0) presets.default.cfg else null;
    if (text) |t| {
        const parsed = try metadesk.parseText(arena, "", try arena.dupe(u8, t));
        try patterns.appendTree(arena, &out, parsed.root);
    }
    return .{ .patterns = out.items };
}

/// Adds a white color with no tags, for the user to fill in, naming the
/// default preset the theme when it has none to build on
/// (`add_theme_color`); `file` is as for `build`.
pub fn addNewColor(self: *Settings, file: ?[]const u8) Allocator.Error!void {
    if (self.themeText(file) == null) try self.setTheme(presets.default.display_name);
    try self.addColor("", "0xffffffff");
}

/// Makes the theme's colors the user's own, in place of those they had,
/// and names no theme (`fork_theme`); `file` is as for `build`.
pub fn fork(self: *Settings, file: ?[]const u8) Allocator.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = self.themeText(file) orelse presets.default.cfg;
    const parsed = try metadesk.parseText(arena, "", try arena.dupe(u8, text));
    self.clearColors();
    var it: ?*Node = parsed.root;
    while (it) |n| : (it = n.recDepthFirstPre(parsed.root).next) {
        if (!std.mem.eql(u8, n.string, "theme_color")) continue;
        try self.addColor(try raw(arena, n, "tags"), try raw(arena, n, "value"));
    }
    self.gpa.free(self.theme);
    self.theme = "";
}

/// The user's colors alone as config text, a theme file's
/// (`save_theme`).
pub fn colorsText(self: *const Settings, gpa: Allocator) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts: std.ArrayList([]const u8) = .empty;
    for (self.colors.items) |c| try parts.append(arena, try colorText(arena, c));
    return std.mem.concat(gpa, u8, parts.items);
}

/// Names the theme file `name`, just saved with the user's colors, the
/// theme, which then has them in place of the user's
/// (`save_and_set_theme`).
pub fn setSaved(self: *Settings, name: []const u8) Allocator.Error!void {
    try self.setTheme(name);
    self.clearColors();
}

fn colorText(arena: Allocator, c: Color) Allocator.Error![]const u8 {
    const n = try node(arena, null, "theme_color");
    _ = try node(arena, try node(arena, n, "tags"), c.tags);
    _ = try node(arena, try node(arena, n, "value"), c.value);
    return metadesk.text(arena, n);
}

/// The settings as config text, which `read` reads back; empty when the
/// user has set nothing.
pub fn write(self: *const Settings, gpa: Allocator) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts: std.ArrayList([]const u8) = .empty;
    if (self.theme.len != 0) {
        const t = try node(arena, null, "theme");
        _ = try node(arena, t, self.theme);
        try parts.append(arena, try metadesk.text(arena, t));
    }
    if (self.use_project_theme) |b| {
        const u = try node(arena, null, "use_project_theme");
        _ = try node(arena, u, if (b) "1" else "0");
        try parts.append(arena, try metadesk.text(arena, u));
    }
    for (self.colors.items) |c| try parts.append(arena, try colorText(arena, c));
    return std.mem.concat(gpa, u8, parts.items);
}
