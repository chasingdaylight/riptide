//! A Disassembly tab's settings, with the defaults of the reference's
//! `disasm` schema (`src/raddbg/raddbg.mdesk`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools; and their
//! rows in the tab's settings. Its `arch` is x64 alone here.
// cspell:ignore dasm

const std = @import("std");
const debug = @import("../../../debug/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const layout = @import("layout.zig");
const memory_settings = @import("../memory/settings.zig");

const core = ui.core;
const text = debug.disasm.text;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Syntax = debug.disasm.Syntax;
const Tab = ui.panels.Tab;

pub const Settings = struct {
    show_addresses: bool = true,
    show_code_bytes: bool = false,
    show_source_lines: bool = true,
    show_symbol_names: bool = true,
    show_line_numbers: bool = true,
    syntax: Syntax = .intel,
    /// The bytes disassembled.
    size: u64 = layout.default_size,

    /// `DASM_StyleFlags`, as the view makes them from its settings.
    pub fn style(s: Settings) text.StyleFlags {
        return .{
            .addresses = s.show_addresses,
            .code_bytes = s.show_code_bytes,
            .source_files_names = s.show_source_lines,
            .source_lines = s.show_source_lines,
            .symbol_names = s.show_symbol_names,
        };
    }
};

const Flag = struct { name: []const u8, label: []const u8, default: bool };

const flags = [_]Flag{
    .{ .name = "show_addresses", .label = "Show Addresses", .default = true },
    .{ .name = "show_code_bytes", .label = "Show Code Bytes", .default = false },
    .{ .name = "show_source_lines", .label = "Show Source Lines", .default = true },
    .{ .name = "show_symbol_names", .label = "Show Symbol Names", .default = true },
    .{ .name = "show_line_numbers", .label = "Show Line Numbers", .default = true },
};

fn flag(tab: *const Tab, name: []const u8, default: bool) bool {
    const v = tab.setting(name) orelse return default;
    return !(std.mem.eql(u8, v, "0") or std.mem.eql(u8, v, "false"));
}

/// `tab`'s settings; a size out of range is the default.
pub fn of(tab: *const Tab) Settings {
    const size = if (tab.setting("size")) |v| memory_settings.parseAddress(v) orelse 0 else 0;
    return .{
        .show_addresses = flag(tab, flags[0].name, flags[0].default),
        .show_code_bytes = flag(tab, flags[1].name, flags[1].default),
        .show_source_lines = flag(tab, flags[2].name, flags[2].default),
        .show_symbol_names = flag(tab, flags[3].name, flags[3].default),
        .show_line_numbers = flag(tab, flags[4].name, flags[4].default),
        .syntax = if (std.mem.eql(u8, tab.setting("syntax") orelse "", "att")) .att else .intel,
        .size = if (size == 0 or size > 1 << 20) layout.default_size else size,
    };
}

pub const settings: ui.panels.View.Settings = .{ .rows = flags.len + 1, .build = build };

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    for (flags) |f| {
        try ui.panels.TabSettings.rowBegin(s, f.label);
        defer _ = s.rowEnd();
        const on = flag(ctx.tab, f.name, f.default);
        const sig = try widgets.toggleSwitch(s, on, try s.buildArena().print("###{s}", .{f.name}));
        if (sig.pressed()) try ctx.setSetting(f.name, if (on) "0" else "1");
    }
    try ui.panels.TabSettings.rowBegin(s, "Syntax");
    defer _ = s.rowEnd();
    _ = try s.push(.pref_width, s.em(5, 1));
    defer _ = s.pop(.pref_width);
    const now = of(ctx.tab).syntax;
    inline for (.{ Syntax.intel, Syntax.att }, .{ "Intel", "AT&T" }) |choice, label| {
        if (now == choice) _ = try s.setNextTag("pop");
        const sig = try widgets.button(s, label ++ "###syntax_" ++ @tagName(choice));
        if (sig.clicked()) try ctx.setSetting("syntax", @tagName(choice));
    }
}
