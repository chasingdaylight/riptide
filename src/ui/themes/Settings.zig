//! A user's theme as config text: a top-level `theme` that names a preset,
//! and top-level `theme_color`s of the user's own, which come before the
//! preset's patterns and so win over theirs. With neither, the theme is
//! the default preset.
//!
//! After "compute window's theme" of `rd_window_frame` and the `theme` and
//! `theme_colors` settings of the user's schema (`src/raddbg/
//! raddbg_core.c`, `raddbg.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. A name that
//! is no preset's is not read as a file of the themes folder, as the
//! reference does: such a theme has the user's colors alone.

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

/// Names the preset `name` the user's theme.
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

/// The theme, in `arena`: the user's colors, then the preset's.
pub fn build(self: *const Settings, arena: Allocator) Allocator.Error!core.Theme {
    var out: std.ArrayList(core.ThemePattern) = .empty;
    for (self.colors.items) |c| try out.append(arena, try patterns.of(arena, try arena.dupe(u8, c.tags), c.value));
    const preset = presets.fromDisplayName(self.theme) orelse if (self.colors.items.len == 0) presets.default else null;
    if (preset) |p| {
        const parsed = try metadesk.parseText(arena, "", p.cfg);
        try patterns.appendTree(arena, &out, parsed.root);
    }
    return .{ .patterns = out.items };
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
    for (self.colors.items) |c| {
        const n = try node(arena, null, "theme_color");
        _ = try node(arena, try node(arena, n, "tags"), c.tags);
        _ = try node(arena, try node(arena, n, "value"), c.value);
        try parts.append(arena, try metadesk.text(arena, n));
    }
    return std.mem.concat(gpa, u8, parts.items);
}
