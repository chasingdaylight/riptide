//! Views: what a tab shows. A view is a rule (a name, a title and a
//! function that builds its interface in a rectangle), and each tab of it
//! has a state of its own that lasts as long as the tab.
//!
//! After `RD_ViewUIRule`, `RD_ViewState`, `rd_view_ui_rule_from_string`,
//! `rd_view_state_from_cfg` and `rd_view_state_by_size`
//! (`src/raddbg/raddbg_core.h`, `raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference drops a view's state two frames after it was last asked for;
//! here a state goes when its tab does.

const std = @import("std");
const core = @import("../core/__root__.zig");
const icons = @import("../icons/__root__.zig");
const Panel = @import("Panel.zig");
const Tree = @import("Tree.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Id = Panel.Id;
const Tab = Panel.Tab;

/// What a view's function is given.
pub const Context = struct {
    ui: *core.State,
    /// Where the view is, in the window.
    rect: Bounds,
    tab: *const Tab,
    /// The tree the tab is in, which sets its settings.
    tree: *Tree,
    states: *States,
    /// The program's, as the frame was given it.
    user: ?*anyopaque,
    /// Set when the view is built as a preview, in the tooltip of a tab
    /// dragged, besides its place in its panel.
    preview: bool = false,

    /// The tab's state of type `T`, made from `T`'s defaults when first
    /// asked for (`rd_view_state`).
    pub fn state(self: Context, comptime T: type) Allocator.Error!*T {
        return self.states.get(T, self.tab.id);
    }

    /// Sets the tab's setting `name` to `value`; empty takes it out.
    pub fn setSetting(self: Context, name: []const u8, value: []const u8) Allocator.Error!void {
        const tab = self.tree.tabFromId(self.tab.id) orelse return;
        try self.tree.setTabSetting(tab, name, value);
    }
};

/// The tab setting of the font size the tab's view is built at, in points
/// (the reference's `tab` schema, which every view's inherits).
pub const font_size_setting = "font_size";

/// The font sizes a tab may have (`@range[6, 72]`).
pub const min_font_size = 6;
pub const max_font_size = 72;

/// `tab`'s own font size, if it has one.
pub fn fontSize(tab: *const Tab) ?f32 {
    const v = tab.setting(font_size_setting) orelse return null;
    const n = std.fmt.parseFloat(f32, v) catch return null;
    return std.math.clamp(@round(n), min_font_size, max_font_size);
}

/// Gives `tab` the font size `points`, clamped to its range.
pub fn setFontSize(tree: *Tree, tab: *Tab, points: f32) Allocator.Error!void {
    var buf: [8]u8 = undefined;
    const size: u32 = @intFromFloat(std.math.clamp(@round(points), min_font_size, max_font_size));
    // two digits always fit
    const text = std.mem.print(&buf, "{d}", .{size}) catch return;
    try tree.setTabSetting(tab, font_size_setting, text);
}

/// Builds `rule`'s view of `ctx.tab` at the tab's font size, if it has one,
/// as the reference builds each view at `rd_font_size()`.
pub fn buildAtTabSize(rule: *const Rule, ctx: Context) core.Error!void {
    const size = fontSize(ctx.tab);
    if (size) |v| _ = try ctx.ui.push(.font_size, v);
    defer if (size != null) {
        _ = ctx.ui.pop(.font_size);
    };
    try rule.build(ctx);
}

pub const BuildFn = *const fn (ctx: Context) core.Error!void;

/// A tab's own title, in `arena`, the frame's.
pub const TitleFn = *const fn (arena: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8;

/// `RD_ViewUIRule`
pub const Rule = struct {
    /// What the layout file names it by.
    name: []const u8,
    /// Its tabs' title, unless `tab_title` gives one.
    title: []const u8,
    build: BuildFn,
    tab_title: ?TitleFn = null,
    /// Drawn before its tabs' titles and its name in menus (the
    /// reference's view tables' `icon`).
    icon: ?icons.Kind = null,
    /// Its tabs' settings; a tab of a view without them has no gear button.
    settings: ?Settings = null,
};

/// A view's tab settings, which `tab_settings` shows in a floating view:
/// `rows` rows of `settings_row_ems` ems each, which `build` lays out in
/// its context's rectangle.
pub const Settings = struct { rows: u32, build: BuildFn };

pub const settings_row_ems = 2.4;

/// The rule named `name` (`rd_view_ui_rule_from_string`).
pub fn ruleFromName(rules: []const Rule, name: []const u8) ?*const Rule {
    for (rules) |*r| if (std.mem.eql(u8, r.name, name)) return r;
    return null;
}

/// Each tab's state, by tab.
pub const States = struct {
    gpa: Allocator,
    map: std.AutoHashMapUnmanaged(Id, []align(max_align) u8) = .empty,

    const max_align = 16;

    pub fn init(gpa: Allocator) States {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *States) void {
        var it = self.map.valueIterator();
        while (it.next()) |v| self.gpa.free(v.*);
        self.map.deinit(self.gpa);
    }

    /// Tab `id`'s state of type `T`, a plain struct whose fields all have
    /// defaults, made from them when first asked for; asked for as a type
    /// of another size, it starts again.
    pub fn get(self: *States, comptime T: type, id: Id) Allocator.Error!*T {
        comptime std.debug.assert(@alignOf(T) <= max_align);
        const entry = try self.map.getOrPut(self.gpa, id);
        if (!entry.found_existing or entry.value_ptr.len != @sizeOf(T)) {
            const bytes = self.gpa.alignedAlloc(u8, .fromByteUnits(max_align), @sizeOf(T)) catch |err| {
                if (!entry.found_existing) self.map.removeByPtr(entry.key_ptr);
                return err;
            };
            if (entry.found_existing) self.gpa.free(entry.value_ptr.*);
            entry.value_ptr.* = bytes;
            const s: *T = @ptrCast(bytes.ptr);
            s.* = .{};
        }
        return @ptrCast(entry.value_ptr.*.ptr);
    }

    /// Tab `id`'s state of type `T` if it has one, without making it.
    pub fn find(self: *const States, comptime T: type, id: Id) ?*T {
        const bytes = self.map.get(id) orelse return null;
        if (bytes.len != @sizeOf(T)) return null;
        return @ptrCast(bytes.ptr);
    }

    /// Drops the states of tabs no longer in `tree`.
    pub fn prune(self: *States, tree: *const Tree) void {
        var it = self.map.iterator();
        while (it.next()) |e| {
            if (tree.tabFromId(e.key_ptr.*) != null) continue;
            self.gpa.free(e.value_ptr.*);
            self.map.removeByPtr(e.key_ptr);
            it = self.map.iterator();
        }
    }
};
