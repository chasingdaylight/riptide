//! The whitespace of the texts (#282, on rstd's `text.whitespace`, N300):
//! the indentation a text tab types and the columns of a tab, from the
//! tab's settings, the project's or the file's own lines; trailing spaces
//! and tabs taken out when a text is saved; and the commands that make
//! the line endings one kind or take the trailing whitespace out, each one
//! step of the history.

const std = @import("std");
const documents = @import("documents.zig");
const shown = @import("shown.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const settings_text = @import("settings_text.zig");
const Settings = @import("../project/Settings.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const Tab = ui.panels.Tab;
const whitespace = @import("rstd").text.whitespace;
const Indent = whitespace.Indent;

/// A text tab's setting of its indentation, as the project's is written.
pub const indentation_setting = "indentation";
/// A text tab's setting of whether saving trims its lines (1 or 0).
pub const trim_setting = "trim_trailing_whitespace";

pub const Kind = enum { use_lf_line_endings, use_crlf_line_endings, remove_trailing_whitespace };

pub const specs = [_]Spec{
    .{ .name = "use_lf_line_endings", .display_name = "Use LF Line Endings", .description = "Makes every line ending of the file LF, and the ending of new lines.", .search_tags = "line endings,newline,unix,convert" },
    .{ .name = "use_crlf_line_endings", .display_name = "Use CRLF Line Endings", .description = "Makes every line ending of the file CRLF, and the ending of new lines.", .search_tags = "line endings,newline,windows,convert" },
    .{ .name = "remove_trailing_whitespace", .display_name = "Remove Trailing Whitespace", .description = "Takes the spaces and tabs at the ends of the file's lines out.", .search_tags = "trim,spaces,whitespace" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The project's settings; null without a way to read files.
fn project(fr: *Frame) Allocator.Error!?*const Settings {
    const io = fr.io orelse return null;
    return &(try fr.projects.get(io)).settings;
}

/// The indentation `tab` types in `d`: the tab's own, else the project's,
/// else what the file's lines use, else 4 spaces.
pub fn indent(fr: *Frame, tab: *const Tab, d: *const documents.Document) Allocator.Error!Indent {
    if (tab.setting(indentation_setting)) |v| if (Settings.parseIndent(v)) |i| return i;
    if (try project(fr)) |s| if (s.indentation) |i| return i;
    return d.indent orelse .{};
}

/// The columns a tab takes: the project's `tab_width`.
pub fn tabWidth(fr: *Frame) Allocator.Error!u8 {
    return if (try project(fr)) |s| s.tab_width else 4;
}

/// Whether `tab` trims its text's lines when saved: its own setting, else
/// the project's.
pub fn trims(fr: *Frame, tab: *const Tab) Allocator.Error!bool {
    return settings_text.flag(tab.setting(trim_setting) orelse "") orelse projectTrims(fr);
}

fn projectTrims(fr: *Frame) Allocator.Error!bool {
    return if (try project(fr)) |s| s.trim_trailing_whitespace else true;
}

/// Takes the trailing whitespace out of `d` before it is saved, if the
/// setting of `tab`, which saves it, says so; for no tab, that of the
/// first text tab showing `d` with a setting of its own, else the
/// project's.
pub fn beforeSave(fr: *Frame, d: *documents.Document, tab: ?*const Tab) Allocator.Error!void {
    const on = if (tab) |t| try trims(fr, t) else settings_text.flag(shown.textTabSetting(fr, d, trim_setting) orelse "") orelse try projectTrims(fr);
    if (!on) return;
    _ = whitespace.trimTrailing(fr.documents.gpa, &d.buf) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.RangeOutsideText, error.RangesOverlap => std.debug.panic("trimming was out of order: {t}", .{err}),
    };
}

/// Runs `kind` on the text tab `tab`'s file.
pub fn run(fr: *Frame, kind: Kind, tab: u64) Allocator.Error!void {
    const t = fr.textTab(tab) orelse return;
    const d = fr.documents.find(t.expr) orelse return;
    const gpa = fr.documents.gpa;
    const done = (switch (kind) {
        .use_lf_line_endings => whitespace.convertLineEndings(gpa, &d.buf, .lf),
        .use_crlf_line_endings => whitespace.convertLineEndings(gpa, &d.buf, .crlf),
        .remove_trailing_whitespace => if (whitespace.trimTrailing(gpa, &d.buf)) |n| n != 0 else |err| err,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.RangeOutsideText, error.RangesOverlap => std.debug.panic("a whitespace command's edit was out of order: {t}", .{err}),
    };
    if (done) (try fr.panel_frame.states.get(text_view.TabState, t.id)).ed.contain_cursor = true;
}
