//! The User Settings view: the user's theme and fonts, which unusual
//! characters the editor marks (#598), whether the window opens again as it
//! was left (#772), the package index's
//! address (`package_index`), the terminal's default profile, scrollback
//! and the user's own profiles (#382), what the agents of a trusted project
//! may do without asking, in the one open or in every one (#588, #683,
//! #685), opencode's entry for RIPTIDE's MCP
//! server to copy into its configuration (#460), the window's
//! `use_project_theme`, and the theme's colors of the user's own, a row
//! each as the RAD Debugger's settings rows; and the Project Theme view,
//! the project's theme and colors (the user's, project's and window's
//! schemas in `src/raddbg/raddbg.mdesk`, with their display names, and the
//! `theme_color` collection with its commands; commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools), with the symbol settings (#387) and the project's `win32_*`
//! exception settings, each by its kind's name, and its analysis's checks
//! (#37). The
//! theme's row lists the presets and the theme files; a font is a file's
//! path or a font's name, opened again when it is set, and the fallback
//! fonts are several, or font packages, separated by `;`; a
//! color is its tags and its value, a hexadecimal number with red in the
//! high byte (`0xff8000ff`). A line edit is edited after a double click
//! or Return, and Return sets it.

const std = @import("std");
const packages = @import("../packages/__root__.zig");
const theme_commands = @import("theme_commands.zig");
const exception_codes = @import("../debug/__root__.zig").engine.exception_codes;
const Check = @import("../project/__root__.zig").analysis.Check;
const ui = @import("../ui/__root__.zig");
const launch = @import("agents/launch.zig");
const trust = @import("trust.zig");
const Frame = @import("Frame.zig");
const Session = @import("session/Session.zig");
const unusual_setting = @import("unusual_setting.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const themes = ui.themes;
const Context = ui.panels.View.Context;

pub const name = "user_settings";
pub const project_name = "project_theme";

const Target = theme_commands.Target;

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
    /// The field being edited, one at a time
    buf: [256]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    /// The name a theme is saved under
    save_buf: [128]u8 = undefined,
    save_len: usize = 0,
};

const FontField = enum { main_font, code_font, font, fallback_fonts };

const Row = union(enum) {
    heading: []const u8,
    theme,
    use_project_theme,
    alternative_font,
    font: FontField,
    unusual_characters,
    restore_session,
    package_index,
    auto_download,
    symbol_path,
    infer_parameters,
    full_memory_crash_dumps,
    exception: usize,
    analysis: Check,
    terminal_default,
    terminal_scrollback,
    terminal_host,
    terminal_profile: usize,
    terminal_add,
    agents: trust.Switch,
    opencode_mcp,
    color: usize,
    color_buttons,
    save_name,
    save_buttons,
};

fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

pub fn build(ctx: Context) core.Error!void {
    return buildOf(ctx, .user);
}

pub fn buildProject(ctx: Context) core.Error!void {
    return buildOf(ctx, .project);
}

fn buildOf(ctx: Context, target: Target) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx) orelse return;
    const st = try ctx.state(TabState);
    const arena = s.buildArena();
    const fonts = &fr.font_settings;
    const theme = try theme_commands.settingsOf(fr, target);

    var rows: std.ArrayList(Row) = .empty;
    switch (target) {
        .user => {
            try rows.appendSlice(arena, &.{ .{ .heading = "Theme and fonts" }, .theme, .use_project_theme, .alternative_font });
            if (fonts.use_alternative_font_for_ui orelse true) {
                try rows.appendSlice(arena, &.{ .{ .font = .main_font }, .{ .font = .code_font } });
            } else try rows.append(arena, .{ .font = .font });
            try rows.append(arena, .{ .font = .fallback_fonts });
            try rows.appendSlice(arena, &.{ .{ .heading = "Editor" }, .unusual_characters, .restore_session, .{ .heading = "Packages" }, .package_index, .{ .heading = "Debug info" }, .auto_download, .symbol_path, .infer_parameters, .{ .heading = "Crash dumps" }, .full_memory_crash_dumps, .{ .heading = "Terminal" }, .terminal_default, .terminal_scrollback, .terminal_host });
            for (0..fr.terminals.profiles.own.items.len) |i| try rows.append(arena, .{ .terminal_profile = i });
            try rows.append(arena, .terminal_add);
            try rows.appendSlice(arena, &.{ .{ .heading = "Agents in trusted projects, without asking" }, .{ .agents = .control }, .{ .agents = .commands }, .{ .agents = .every } });
            if (try hasOpencode(fr, arena)) try rows.append(arena, .opencode_mcp);
        },
        .project => try rows.appendSlice(arena, &.{ .{ .heading = "Theme" }, .theme }),
    }
    try rows.append(arena, .{ .heading = "Theme colors" });
    for (0..theme.colors.items.len) |i| try rows.append(arena, .{ .color = i });
    try rows.appendSlice(arena, &.{ .color_buttons, .save_name, .save_buttons });
    // the project's checks and exception filters after its theme
    if (target == .project and fr.projects.current != null) {
        try rows.append(arena, .{ .heading = "Analysis" });
        for (std.enums.values(Check)) |c| try rows.append(arena, .{ .analysis = c });
        try rows.append(arena, .{ .heading = "Break on Win32 exceptions" });
        for (0..exception_codes.kinds.len) |i| try rows.append(arena, .{ .exception = i });
    }

    // the line edits' navigating parent
    _ = try s.setNext(.focus_hot, .on);
    _ = try s.setNext(.focus_active, .on);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const nav = try s.buildBoxFromString(flag.default_focus_nav_y, "###user_settings");
    _ = try s.push(.parent, nav);
    defer _ = s.pop(.parent);

    const fs = s.top(.font_size);
    const params: widgets.ScrollListParams = .{
        .dim_px = ctx.rect.size(),
        .row_height_px = @floor(fs * 2.4),
        .cursor_range = .{ .{}, .{} },
        .item_range = .{ .max = @intCast(rows.items.len) },
    };
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const out = try row(fr, s, st, target, ctx.tab.id, rows.items[@intCast(i)]);
        if (out.editing) fr.text_edit_mode = true;
        pressed = pressed or out.pressed;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
}

/// What a row's widgets did.
const Outcome = struct { editing: bool = false, pressed: bool = false };

fn row(fr: *Frame, s: *core.State, st: *TabState, target: Target, tab: u64, r: Row) core.Error!Outcome {
    const arena = s.buildArena();
    st.edit.buffer = &st.buf;
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    defer _ = s.rowEnd();
    _ = try s.spacer(s.em(0.5, 1));
    switch (r) {
        .heading => |text| {
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try widgets.label(s, text);
        },
        .theme => {
            try nameCell(s, switch (target) {
                .user => "User Theme",
                .project => "Project Theme",
            });
            const settings = try theme_commands.settingsOf(fr, target);
            // the user's: the default preset when it names none, as its colors are then
            const shown = if (settings.theme.len != 0) settings.theme else if (target == .user and settings.colors.items.len == 0) themes.presets.default.display_name else "None";
            _ = try s.setNext(.pref_width, s.em(16, 1));
            const sig = try widgets.button(s, try arena.print("{s}###user_theme", .{shown}));
            if (sig.clicked()) fr.lister.openWith(themes.commands.themes, false, sig.box.key);
            return .{ .pressed = sig.pressed() };
        },
        .use_project_theme => {
            try nameCell(s, "Use Project Theme");
            const on = fr.theme_settings.use_project_theme orelse true;
            const sig = try widgets.toggleSwitch(s, on, "###use_project_theme");
            if (sig.pressed()) {
                fr.theme_settings.use_project_theme = !on;
                try fr.applyTheme();
            }
            return .{ .pressed = sig.pressed() };
        },
        .alternative_font => {
            try nameCell(s, "Use Alternative Font For UI");
            const on = fr.font_settings.use_alternative_font_for_ui orelse true;
            const sig = try widgets.toggleSwitch(s, on, "###alternative_font");
            if (sig.pressed()) {
                fr.font_settings.use_alternative_font_for_ui = !on;
                fr.fonts_changed = true;
            }
            return .{ .pressed = sig.pressed() };
        },
        .font => |f| {
            try nameCell(s, switch (f) {
                .main_font => "UI Font",
                .code_font => "Code Font",
                .font => "Font",
                .fallback_fonts => "Fallback Fonts",
            });
            const field = switch (f) {
                inline else => |t| &@field(fr.font_settings, @tagName(t)),
            };
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const sig = try widgets.lineEdit(s, &st.edit, field.*, try arena.print("###{t}", .{f}));
            if (sig.committed()) {
                try fr.font_settings.set(field, st.edit.text());
                fr.fonts_changed = true;
            }
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .unusual_characters => {
            try nameCell(s, "Mark Unusual Characters");
            _ = try s.push(.pref_width, s.em(13, 1));
            defer _ = s.pop(.pref_width);
            var out: Outcome = .{};
            for (std.enums.values(unusual_setting.Marking)) |m| {
                if (m == fr.unusual_marking) _ = try s.setNextTag("pop");
                const sig = try widgets.button(s, try arena.print("{s}###unusual_characters_{t}", .{ unusual_setting.label(m), m }));
                if (sig.clicked()) fr.unusual_marking = m;
                out.pressed = out.pressed or sig.pressed();
            }
            return out;
        },
        .restore_session => {
            try nameCell(s, "Reopen As It Was Left");
            const sig = try widgets.toggleSwitch(s, fr.session.on, "###restore_session");
            if (sig.pressed()) try Session.turn(fr, !fr.session.on);
            return .{ .pressed = sig.pressed() };
        },
        .package_index => {
            try nameCell(s, "Package Index");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const sig = try widgets.lineEdit(s, &st.edit, fr.packages.indexAddress(), "###package_index");
            if (sig.committed()) {
                // the default's address is kept as no setting
                const text = st.edit.text();
                try fr.packages.setAddress(if (std.mem.eql(u8, std.mem.trim(u8, text, " "), packages.Cache.default_address)) "" else text);
            }
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .auto_download => {
            try nameCell(s, "Auto Download Debug Info");
            const on = fr.symbols.value.download;
            const sig = try widgets.toggleSwitch(s, on, "###auto_download_debug_info");
            if (sig.pressed()) {
                fr.symbols.value.download = !on;
                try applySymbols(fr);
            }
            return .{ .pressed = sig.pressed() };
        },
        .infer_parameters => {
            try nameCell(s, "Infer Parameters");
            const sig = try widgets.toggleSwitch(s, fr.infer_parameters, "###infer_parameters");
            if (sig.pressed()) {
                fr.infer_parameters = !fr.infer_parameters;
                fr.debugger.tables.evaluator.invalidate();
            }
            return .{ .pressed = sig.pressed() };
        },
        .full_memory_crash_dumps => {
            try nameCell(s, "Full Memory In Crash Dumps");
            const sig = try widgets.toggleSwitch(s, fr.full_memory_crash_dumps, "###full_memory_crash_dumps");
            if (sig.pressed()) fr.full_memory_crash_dumps = !fr.full_memory_crash_dumps;
            return .{ .pressed = sig.pressed() };
        },
        .symbol_path => {
            try nameCell(s, "Symbol Path");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const sig = try widgets.lineEdit(s, &st.edit, try fr.symbols.pathText(arena), "###symbol_path");
            if (sig.committed()) {
                try fr.symbols.setPath(st.edit.text());
                try applySymbols(fr);
            }
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .exception => |i| return exceptionRow(fr, s, i),
        .analysis => |c| return analysisRow(fr, s, c),
        .terminal_default => {
            try nameCell(s, "Default Terminal Profile");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const p = &fr.terminals.profiles;
            const sig = try widgets.lineEdit(s, &st.edit, p.default().name, "###terminal_default");
            if (sig.committed()) try p.setDefault(st.edit.text());
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .terminal_scrollback => {
            try nameCell(s, "Terminal Scrollback");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const p = &fr.terminals.profiles;
            const sig = try widgets.lineEdit(s, &st.edit, try arena.print("{d}", .{p.lines()}), "###terminal_scrollback");
            if (sig.committed()) p.setScrollback(st.edit.text());
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .terminal_host => {
            try nameCell(s, "Terminal Host");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const p = &fr.terminals.profiles;
            const sig = try widgets.lineEdit(s, &st.edit, @tagName(p.host), "###terminal_host");
            if (sig.committed()) p.setHost(st.edit.text());
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        // a profile taken out by an earlier row of this frame
        .terminal_profile => |i| if (i < fr.terminals.profiles.own.items.len) return profileRow(fr, s, st, i),
        .terminal_add => {
            _ = try s.setNext(.pref_width, s.em(14, 1));
            const sig = try widgets.button(s, "Add Terminal Profile###terminal_add");
            if (sig.clicked()) try fr.terminals.profiles.addProfile("New Profile", "cmd.exe");
            return .{ .pressed = sig.pressed() };
        },
        .agents => |which| return agentsRow(fr, s, which),
        .opencode_mcp => {
            try nameCell(s, "opencode's MCP Entry");
            const entry = try launch.opencodeEntry(arena, fr.mcp.exe);
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try widgets.label(s, entry);
            _ = try s.setNext(.pref_width, s.em(6, 1));
            const sig = try widgets.button(s, "Copy###opencode_mcp_copy");
            if (sig.clicked()) s.output.clipboard_text = entry;
            return .{ .pressed = sig.pressed() };
        },
        .color => |i| return colorRow(fr, s, st, target, i),
        .color_buttons => return buttons(fr, s, tab, &.{ themes.commands.add_theme_color, themes.commands.fork_theme }, ""),
        .save_name => {
            try nameCell(s, "Save As");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const sig = try widgets.lineEdit(s, &st.edit, st.save_buf[0..st.save_len], "###save_theme_name");
            if (sig.committed()) {
                const text = st.edit.text();
                st.save_len = @min(text.len, st.save_buf.len);
                @memcpy(st.save_buf[0..st.save_len], text[0..st.save_len]);
            }
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .save_buttons => return buttons(fr, s, tab, &.{ themes.commands.save_theme, themes.commands.save_and_set_theme }, st.save_buf[0..st.save_len]),
    }
    return .{};
}

/// A color's row: a swatch, its tags, its value and a button that takes
/// it out (`remove_cfg`).
fn colorRow(fr: *Frame, s: *core.State, st: *TabState, target: Target, i: usize) core.Error!Outcome {
    const arena = s.buildArena();
    const settings = try theme_commands.settingsOf(fr, target);
    var out: Outcome = .{};
    {
        const rgba = std.fmt.parseInt(u32, settings.colors.items[i].value, 0) catch 0;
        _ = try s.push(.background_color, themes.patterns.linear(rgba));
        defer _ = s.pop(.background_color);
        _ = try s.setNext(.pref_width, s.em(2, 1));
        _ = try s.buildBoxFromString(flag.draw_border | flag.draw_background, "");
    }
    _ = try s.spacer(s.em(0.5, 1));
    inline for (.{ "tags", "value" }, .{ 0.6, 0.4 }) |field, share| {
        _ = try s.setNext(.pref_width, .pct(share, 0));
        // read again for each field, as setting one replaces both strings
        const now = settings.colors.items[i];
        const sig = try widgets.lineEdit(s, &st.edit, @field(now, field), try arena.print("###color_{s}_{d}", .{ field, i }));
        if (sig.committed()) {
            const tags = if (std.mem.eql(u8, field, "tags")) st.edit.text() else now.tags;
            const value = if (std.mem.eql(u8, field, "value")) st.edit.text() else now.value;
            try settings.setColor(i, tags, value);
            try theme_commands.changed(fr, target);
        }
        out.editing = out.editing or sig.box.has(flag.clip);
        out.pressed = out.pressed or sig.pressed();
    }
    _ = try s.setNext(.pref_width, s.em(2.5, 1));
    const remove = try ui.icons.button(s, .x, try arena.print("###color_remove_{d}", .{i}));
    if (remove.clicked()) {
        settings.removeColor(i);
        try theme_commands.changed(fr, target);
    }
    out.pressed = out.pressed or remove.pressed();
    return out;
}

/// The symbol settings put in force in the engine, if it is running.
fn applySymbols(fr: *Frame) core.Error!void {
    const e = if (fr.debugger.engine) |*e| e else return;
    if (e.di.symbols) |*sym| try sym.set(fr.symbols.value);
}

/// Exception kind `i`'s row: its name and whether its first chance stops the
/// program; a change is written to the project's settings.
fn exceptionRow(fr: *Frame, s: *core.State, i: usize) core.Error!Outcome {
    const p = if (fr.projects.current) |*p| p else return .{};
    const k = exception_codes.kinds[i];
    // its names are longer than the other settings'
    _ = try s.setNext(.pref_width, s.em(28, 1));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, k.display);
    const filters = &p.settings.debugging.exception_filters;
    const on = filters.isSet(i);
    const sig = try widgets.toggleSwitch(s, on, try s.buildArena().print("###{s}{s}", .{ exception_codes.setting_prefix, k.name }));
    if (sig.pressed()) {
        filters.setValue(i, !on);
        if (fr.io) |io| p.saveSettings(io) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
        };
    }
    return .{ .pressed = sig.pressed() };
}

/// Whether the check `c` of the analysis runs (#37); a change is written
/// to the project's settings.
fn analysisRow(fr: *Frame, s: *core.State, c: Check) core.Error!Outcome {
    const p = if (fr.projects.current) |*p| p else return .{};
    try nameCell(s, switch (c) {
        .ast_check => "Zig: ast-check",
        .check_build => "Zig: Check Build",
        .clang_tidy => "C: clang-tidy",
        .clang_analyzer => "C: Clang Static Analyzer",
    });
    const on = p.settings.analysis.contains(c);
    const sig = try widgets.toggleSwitch(s, on, try s.buildArena().print("###{t}", .{c}));
    if (sig.pressed()) {
        p.settings.analysis.setPresent(c, !on);
        if (fr.io) |io| p.saveSettings(io) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotWrite => fr.setStatus("The change is kept until the project's settings can be written"),
        };
    }
    return .{ .pressed = sig.pressed() };
}

/// A profile of the user's own: its name, its command line and a button
/// that takes it out.
fn profileRow(fr: *Frame, s: *core.State, st: *TabState, i: usize) core.Error!Outcome {
    const arena = s.buildArena();
    const p = &fr.terminals.profiles;
    var out: Outcome = .{};
    inline for (.{ "name", "command" }, .{ 0.3, 0.7 }) |field, share| {
        _ = try s.setNext(.pref_width, .pct(share, 0));
        const now = p.own.items[i];
        const sig = try widgets.lineEdit(s, &st.edit, @field(now, field), try arena.print("###terminal_profile_{s}_{d}", .{ field, i }));
        if (sig.committed()) {
            const n = if (std.mem.eql(u8, field, "name")) st.edit.text() else now.name;
            const c = if (std.mem.eql(u8, field, "command")) st.edit.text() else now.command;
            try p.setProfile(i, n, c);
        }
        out.editing = out.editing or sig.box.has(flag.clip);
        out.pressed = out.pressed or sig.pressed();
    }
    _ = try s.setNext(.pref_width, s.em(2.5, 1));
    const remove = try ui.icons.button(s, .x, try arena.print("###terminal_profile_remove_{d}", .{i}));
    if (remove.clicked()) p.removeProfile(i);
    out.pressed = out.pressed or remove.pressed();
    return out;
}

/// A button per command of `names`, each queued with `string` for the
/// tab `tab`.
fn buttons(fr: *Frame, s: *core.State, tab: u64, names: []const []const u8, string: []const u8) core.Error!Outcome {
    const arena = s.buildArena();
    var out: Outcome = .{};
    _ = try s.push(.pref_width, s.em(14, 1));
    defer _ = s.pop(.pref_width);
    for (names) |n| {
        const spec = ui.commands.Spec.fromName(&themes.commands.specs, n) orelse continue;
        const sig = try widgets.button(s, try arena.print("{s}###{s}", .{ spec.display_name, n }));
        if (sig.clicked()) try fr.queue.push(n, .{ .tab = tab, .string = string });
        out.pressed = out.pressed or sig.pressed();
    }
    return out;
}

/// The setting's name, left of its value.
fn nameCell(s: *core.State, string: []const u8) core.Error!void {
    _ = try s.setNext(.pref_width, s.em(17, 1));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, string);
}

/// The row of a setting that lets agents act without asking: turned on
/// only while a trusted project is open (#683), and for that project alone
/// unless the settings hold in every trusted one (#685).
fn agentsRow(fr: *Frame, s: *core.State, which: trust.Switch) core.Error!Outcome {
    try nameCell(s, switch (which) {
        .control => "Control the Debugger",
        .commands => "Run Commands",
        .every => "In Every Trusted Project",
    });
    const on = trust.isOn(fr, which);
    const sig = sig: {
        // the switch's own column would take the rest of the row
        _ = try s.setNext(.pref_width, s.em(4.5, 1));
        _ = try s.rowBegin();
        defer _ = s.rowEnd();
        break :sig try widgets.toggleSwitch(s, on, switch (which) {
            .control => "###" ++ trust.control_setting,
            .commands => "###" ++ trust.commands_setting,
            .every => "###" ++ trust.every_setting,
        });
    };
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, if (!trust.trusted(fr))
        "Only while a trusted project is open"
    else if (which == .every)
        "The two above, in place of each project's own"
    else if (fr.trust.every)
        "In every trusted project"
    else
        "In this project");
    if (sig.pressed()) {
        const arena = s.buildArena();
        if (!try trust.set(fr, which, !on, arena))
            fr.setStatus(if (fr.projects.current == null) "Open a project and trust it first" else "Trust this project first, with the shield at the end of this bar")
        else if (!fr.user_unsaved)
            fr.setStatus(if (trust.words(if (fr.trust.every) fr.trust.shared else trust.allowed(fr))) |what|
                try arena.print("Agents {s} without asking in {s}", .{ what, if (fr.trust.every) "every trusted project" else "this project" })
            else
                "RIPTIDE asks before an agent runs a command or controls the debugger");
    }
    return .{ .pressed = sig.pressed() };
}

/// Whether a profile runs opencode, whose configuration takes RIPTIDE's MCP
/// server from an entry the user adds.
fn hasOpencode(fr: *Frame, arena: std.mem.Allocator) std.mem.Allocator.Error!bool {
    if (fr.mcp.exe.len == 0) return false;
    for (try fr.terminals.profiles.agents(arena)) |p| if (p.agent == .opencode) return true;
    return false;
}
