//! RIPTIDE's own settings for a project, kept in the project's folder as
//! config text in the user file's format, in a file named after the RAD
//! Debugger's project file (`default.raddbg_project`): the language new
//! forms are written in, the Zig that builds the project, the build's
//! steps that build and run it, the language servers, and the project's
//! own theme and colors, as the RAD Debugger's project has (`theme` and
//! `theme_colors` of its project schema), and how its texts are indented and
//! saved (#282, #291), and the debugger's targets and breakpoints, as the
//! reference's project keeps them (#250). A setting the file does not give
//! keeps its default.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const whitespace = @import("rstd").text.whitespace;
const settings_text = @import("../ide/settings_text.zig");
const ThemeSettings = @import("../ui/themes/Settings.zig");
const Debugging = @import("debugging.zig").Debugging;

const Allocator = std.mem.Allocator;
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
/// The debugger's targets and breakpoints (#250).
debugging: Debugging,

/// The string settings, by name.
const strings = [_][]const u8{ "zig", "build_step", "run_step", "zig_server", "c_server" };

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

/// The step `run` runs: `run_step`, or `run`.
pub fn runStep(self: *const Settings) []const u8 {
    return if (self.run_step.len == 0) "run" else self.run_step;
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
    if (try settings_text.value(arena, parsed.root, "trim_trailing_whitespace")) |v| self.trim_trailing_whitespace = !std.mem.eql(u8, v, "0");
    if (try settings_text.value(arena, parsed.root, "format_on_save")) |v| self.format_on_save = !std.mem.eql(u8, v, "0");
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
    try parts.append(arena, try self.theme.write(arena));
    try parts.append(arena, try self.debugging.write(arena));
    return std.mem.concat(gpa, u8, parts.items);
}
