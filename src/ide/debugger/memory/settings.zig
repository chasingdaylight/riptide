//! A Memory tab's settings, with the defaults and ranges of the reference's
//! `memory` schema (`src/raddbg/raddbg.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The cursor
//! and the mark are kept there too, as the reference keeps them; its
//! switches are rows of the tab's settings.

const std = @import("std");
const settings_text = @import("../../settings_text.zig");
const ui = @import("../../../ui/__root__.zig");

const core = ui.core;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Panel.Tab;

pub const Settings = struct {
    /// The cursor's and the mark's addresses; null where not set.
    cursor: ?u64 = null,
    mark: ?u64 = null,
    cursor_size: u64 = 1,
    num_columns: u64 = 16,
    auto_columns: bool = false,
    track_mark_to_cursor: bool = true,
    allow_mutation: bool = true,
    peek_as_unsigned: bool = true,
    peek_as_signed: bool = true,
    peek_as_float: bool = true,
    /// The bytes viewed, from the address; 0 for the evaluation's own size.
    size: u64 = 0,
    zoom: f32 = 1,
};

/// `text` as a number, decimal or `0x` hexadecimal.
pub fn parseAddress(text: []const u8) ?u64 {
    const t = std.mem.trim(u8, text, " \t");
    if (std.ascii.startsWithIgnoreCase(t, "0x")) return std.fmt.parseInt(u64, t[2..], 16) catch null;
    return std.fmt.parseInt(u64, t, 10) catch null;
}

fn flag(tab: *const Tab, name: []const u8, default: bool) bool {
    return settings_text.flag(tab.setting(name) orelse "") orelse default;
}

fn number(tab: *const Tab, name: []const u8, default: u64, min: u64, max: u64) u64 {
    const v = tab.setting(name) orelse return default;
    return std.math.clamp(parseAddress(v) orelse return default, min, max);
}

/// `tab`'s settings, each clamped to its range.
pub fn of(tab: *const Tab) Settings {
    var s: Settings = .{
        .cursor_size = number(tab, "cursor_size", 1, 1, 16),
        .num_columns = number(tab, "num_columns", 16, 1, 64),
        .auto_columns = flag(tab, "auto_columns", false),
        .track_mark_to_cursor = flag(tab, "track_mark_to_cursor", true),
        .allow_mutation = flag(tab, "allow_mutation", true),
        .peek_as_unsigned = flag(tab, "peek_as_unsigned", true),
        .peek_as_signed = flag(tab, "peek_as_signed", true),
        .peek_as_float = flag(tab, "peek_as_float", true),
        .size = number(tab, "size", 0, 0, std.math.maxInt(u64)),
    };
    if (tab.setting("cursor")) |v| s.cursor = parseAddress(v);
    if (tab.setting("mark")) |v| s.mark = parseAddress(v);
    if (tab.setting("zoom")) |v| s.zoom = std.math.clamp(std.fmt.parseFloat(f32, v) catch 1, 0.5, 2);
    return s;
}

const Flag = struct { name: []const u8, label: []const u8, default: bool };

/// The switches of the schema, by its display names.
const flags = [_]Flag{
    .{ .name = "track_mark_to_cursor", .label = "Track Mark To Cursor", .default = true },
    .{ .name = "allow_mutation", .label = "Allow Mutation", .default = true },
    .{ .name = "auto_columns", .label = "Automatically Size Columns", .default = false },
    .{ .name = "peek_as_unsigned", .label = "Peek As Unsigned", .default = true },
    .{ .name = "peek_as_signed", .label = "Peek As Signed", .default = true },
    .{ .name = "peek_as_float", .label = "Peek As Float", .default = true },
};

/// The rows of the tab's settings: a switch for each.
pub const rows: ui.panels.View.Settings = .{ .rows = flags.len, .build = build };

fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    for (flags) |f| {
        try ui.panels.TabSettings.rowBegin(s, f.label);
        defer _ = s.rowEnd();
        const on = flag(ctx.tab, f.name, f.default);
        const sig = try ui.widgets.toggleSwitch(s, on, try s.buildArena().print("###{s}", .{f.name}));
        if (sig.pressed()) try ctx.setSetting(f.name, if (on) "0" else "1");
    }
}
