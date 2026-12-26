//! RIPTIDE's own settings for a project, kept in the project's folder as
//! config text in the user file's format, in a file named after the RAD
//! Debugger's project file (`default.raddbg_project`): the language new
//! forms are written in, the Zig that builds the project, the build's
//! steps that build, run and test it, the language servers, and the
//! project's own theme and colors, as the RAD Debugger's project has
//! (`theme` and `theme_colors` of its project schema), and how its texts
//! are indented and saved (#282, #291), the build's configurations (#288),
//! the static analysis's checks (#37), the debugger's targets and
//! breakpoints, as the reference's project keeps them (#250), and the debug
//! adapter that debugs in place of its engine (#261). A setting
//! the file does not give keeps its default. What lets the agents act
//! without asking is the user's alone (#588): a project file that sets it
//! is ignored there.

const std = @import("std");
const analysis_mod = @import("analysis.zig");
const configurations_mod = @import("configurations.zig");
const metadesk = @import("rstd").metadesk;
const whitespace = @import("rstd").text.whitespace;
const settings_text = @import("../ide/settings_text.zig");
const ThemeSettings = @import("../ui/themes/Settings.zig");
const Debugging = @import("debugging.zig").Debugging;

const Allocator = std.mem.Allocator;
const Configuration = configurations_mod.Configuration;
const Indent = whitespace.Indent;

const Settings = @This();

/// The settings file, in the project's folder.
pub const file_name = "default.riptide_project";

pub const Language = enum { zig, c };

gpa: Allocator,
/// The language of new forms; Zig when the file does not say.
form_language: Language = .zig,
/// The Zig that builds the project: a path, or empty for `zig` on `PATH`.
zig: []const u8 = "",
/// The step `build` runs: empty for the build's default step.
build_step: []const u8 = "",
/// The step `run` runs.
run_step: []const u8 = "",
/// The step `run_tests` runs.
test_step: []const u8 = "",
/// The language server of Zig files: a path, or empty for none.
zig_server: []const u8 = "",
/// The language server of C files: a path, or empty for none.
c_server: []const u8 = "",
/// The project's theme and colors; none when the file names none.
theme: ThemeSettings,
/// The indentation of the texts (`auto`, `tabs`, or 2, 3, 4 or 8 spaces):
/// null for `auto`, what each text's lines use.
indentation: ?Indent = null,
/// The columns a tab takes, as the RAD Debugger's `tab_width`, 1 to 32.
tab_width: u8 = 4,
/// Whether saving a text takes the spaces and tabs at its lines' ends out.
trim_trailing_whitespace: bool = true,
/// Whether saving a text formats it through its language server first.
format_on_save: bool = false,
/// The checks of the static analysis that run (#37); all by default.
analysis: analysis_mod.Enabled = .full,
/// The step a check build makes: empty for `check`.
check_step: []const u8 = "",
/// The clang-tidy that runs C's checks: a path, or empty for `clang-tidy`
/// on `PATH`, else an installed package's.
clang_tidy_program: []const u8 = "",
/// The build's configurations, in `gpa`, and the name of the one current.
configurations: []Configuration = &.{},
current_configuration: []const u8 = "",
/// Whether the file turned on what only the user's may (`user_only`), and
/// whether the user was told that it is ignored (`ide/trust.zig`).
agent_settings: enum { none, found, said } = .none,
/// The command line of a debug adapter that debugs in place of RIPTIDE's
/// own engine (#261), or `dbgeng` for RIPTIDE's own adapter on Windows's
/// Debugger Engine (#705); empty for the engine.
debug_adapter: []const u8 = "",
/// The debugger's targets and breakpoints (#250).
debugging: Debugging,

/// The string settings, by name.
const strings = [_][]const u8{ "zig", "build_step", "run_step", "test_step", "zig_server", "c_server", "check_step", "clang_tidy_program", "current_configuration", "debug_adapter" };

/// The settings that let agents act without asking: the user's file's only.
const user_only = [_][]const u8{ "agents_control_debugger", "agents_run_commands", "agents_every_trusted_project" };

/// The widths of `whitespace.widths` as the setting writes them.
const width_names = [_][]const u8{ "2", "3", "4", "8" };

/// The indentation an `indentation` setting names; null for `auto` or one
/// not known.
pub fn parseIndent(s: []const u8) ?Indent {
    if (std.mem.eql(u8, s, "tabs")) return .{ .tabs = true };
    for (whitespace.widths, width_names) |w, n| if (std.mem.eql(u8, s, n)) return .{ .width = w };
    return null;
}

/// The `indentation` setting of `indent`.
pub fn indentName(indent: ?Indent) []const u8 {
    const i = indent orelse return "auto";
    if (i.tabs) return "tabs";
    for (whitespace.widths, width_names) |w, n| if (i.width == w) return n;
    return "auto";
}

pub fn init(gpa: Allocator) Settings {
    return .{ .gpa = gpa, .theme = .init(gpa), .debugging = .init(gpa) };
}

pub fn deinit(self: *Settings) void {
    inline for (strings) |name| self.gpa.free(@field(self, name));
    configurations_mod.free(self.gpa, self.configurations);
    self.gpa.free(self.configurations);
    self.debugging.deinit();
    self.theme.deinit();
}

/// The language server of `language`'s files; empty for none.
pub fn server(self: *const Settings, language: Language) []const u8 {
    return switch (language) {
        .zig => self.zig_server,
        .c => self.c_server,
    };
}

/// The step `build` runs: the current configuration's, or `build_step`;
/// empty for the build's default step.
pub fn buildStep(self: *const Settings) []const u8 {
    const c = self.current() orelse return self.build_step;
    return if (c.build_step.len == 0) self.build_step else c.build_step;
}

/// The step `run` runs: `run_step`, or `run`.
pub fn runStep(self: *const Settings) []const u8 {
    return if (self.run_step.len == 0) "run" else self.run_step;
}

/// The step `run_tests` runs: `test_step`, or `test`.
pub fn testStep(self: *const Settings) []const u8 {
    return if (self.test_step.len == 0) "test" else self.test_step;
}

/// The configuration current: the one `current_configuration` names, or
/// the first; null when there is none.
pub fn current(self: *const Settings) ?Configuration {
    for (self.configurations) |c| if (std.mem.eql(u8, c.name, self.current_configuration)) return c;
    return if (self.configurations.len != 0) self.configurations[0] else null;
}

/// Makes the configuration `name` current.
pub fn select(self: *Settings, name: []const u8) Allocator.Error!void {
    const owned = try self.gpa.dupe(u8, name);
    self.gpa.free(self.current_configuration);
    self.current_configuration = owned;
}

/// The settings of config text; the rest of it is passed over.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Settings {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    var self: Settings = .init(gpa);
    errdefer self.deinit();
    const theme: ThemeSettings = try .read(gpa, text);
    self.theme.deinit();
    self.theme = theme;
    // the window's, not the project's
    self.theme.use_project_theme = null;
    if (try settings_text.value(arena, parsed.root, "form_language")) |v| {
        if (std.meta.stringToEnum(Language, v)) |l| self.form_language = l;
    }
    inline for (strings) |name| {
        if (try settings_text.value(arena, parsed.root, name)) |v| @field(self, name) = try gpa.dupe(u8, v);
    }
    if (try settings_text.value(arena, parsed.root, "indentation")) |v| self.indentation = parseIndent(v);
    if (try settings_text.value(arena, parsed.root, "tab_width")) |v| {
        if (std.fmt.parseInt(u8, v, 10)) |n| self.tab_width = std.math.clamp(n, 1, 32) else |_| {}
    }
    if (try settings_text.value(arena, parsed.root, "trim_trailing_whitespace")) |v| self.trim_trailing_whitespace = settings_text.flag(v) orelse self.trim_trailing_whitespace;
    if (try settings_text.value(arena, parsed.root, "format_on_save")) |v| self.format_on_save = settings_text.flag(v) orelse self.format_on_save;
    for (user_only) |name| {
        if (try settings_text.value(arena, parsed.root, name)) |v| if (settings_text.flag(v) orelse true) {
            self.agent_settings = .found;
        };
    }
    for (std.enums.values(analysis_mod.Check)) |c| {
        if (try settings_text.value(arena, parsed.root, @tagName(c))) |v| if (settings_text.flag(v)) |on| self.analysis.setPresent(c, on);
    }
    self.configurations = try configurations_mod.read(gpa, arena, parsed.root);
    try self.debugging.read(parsed.root);
    return self;
}

/// The settings as config text, which `read` reads back: every one, so
/// that the file shows what can be set.
pub fn write(self: *const Settings, gpa: Allocator) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts: std.ArrayList([]const u8) = .empty;
    try parts.append(arena, try settings_text.setting(arena, "form_language", @tagName(self.form_language)));
    inline for (strings) |name| try parts.append(arena, try settings_text.setting(arena, name, @field(self, name)));
    try parts.appendSlice(arena, &.{
        try settings_text.setting(arena, "indentation", indentName(self.indentation)),
        try settings_text.setting(arena, "tab_width", try arena.print("{d}", .{self.tab_width})),
        try settings_text.setting(arena, "trim_trailing_whitespace", if (self.trim_trailing_whitespace) "1" else "0"),
        try settings_text.setting(arena, "format_on_save", if (self.format_on_save) "1" else "0"),
    });
    for (std.enums.values(analysis_mod.Check)) |c| try parts.append(arena, try settings_text.setting(arena, @tagName(c), if (self.analysis.contains(c)) "1" else "0"));
    // one with nothing set shows what can be
    const listed = if (self.configurations.len != 0) self.configurations else &[_]Configuration{.{ .name = "Default" }};
    for (listed) |c| try parts.append(arena, try configurations_mod.text(arena, c));
    try parts.append(arena, try self.theme.write(arena));
    try parts.append(arena, try self.debugging.write(arena));
    return std.mem.concat(gpa, u8, parts.items);
}
