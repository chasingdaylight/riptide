//! The editor's commands on the lines and the text the selections of a
//! text tab touch (rstd's `text.lines`): line comments, moving lines up
//! and down as Visual Studio binds it (Alt+Up, Alt+Down), copying them,
//! sorting them, upper and lower case as Visual Studio binds them
//! (Ctrl+Shift+U, Ctrl+U), and the cursors aligned (rstd's `text.cursors`).
//! Each is one step of the history.

const std = @import("std");
const syntax = @import("../syntax/__root__.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const whitespace = @import("whitespace.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const cursors = @import("rstd").text.cursors;
const lines = @import("rstd").text.lines;

pub const Kind = enum { toggle_comment, move_lines_up, move_lines_down, duplicate_lines, sort_lines, upper_case, lower_case, align_cursors };

pub const specs = [_]Spec{
    .{ .name = "toggle_comment", .display_name = "Toggle Comment", .description = "Comments out the selected lines, or takes their line comments out.", .search_tags = "comment,uncomment,lines" },
    .{ .name = "move_lines_up", .display_name = "Move Lines Up", .description = "Moves the selected lines up by one line.", .search_tags = "lines,swap,move" },
    .{ .name = "move_lines_down", .display_name = "Move Lines Down", .description = "Moves the selected lines down by one line.", .search_tags = "lines,swap,move" },
    .{ .name = "duplicate_lines", .display_name = "Duplicate Lines", .description = "Copies the selected lines below themselves.", .search_tags = "lines,copy,clone" },
    .{ .name = "sort_lines", .display_name = "Sort Lines", .description = "Sorts the selected lines, or every line when no selection spans several.", .search_tags = "lines,order,sort" },
    .{ .name = "upper_case", .display_name = "Upper Case", .description = "Makes the selected letters, or the word at the cursor, upper case.", .search_tags = "case,capitals,uppercase" },
    .{ .name = "lower_case", .display_name = "Lower Case", .description = "Makes the selected letters, or the word at the cursor, lower case.", .search_tags = "case,lowercase" },
    .{ .name = "align_cursors", .display_name = "Align Cursors", .description = "Puts spaces before the cursors further left, so that every cursor is at the same column.", .search_tags = "cursors,carets,columns,align" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The line comment of `path`'s language; null for a language not known.
pub fn commentPrefix(path: []const u8) ?[]const u8 {
    return switch (syntax.Language.fromPath(path) orelse return null) {
        .c, .zig => "//",
        .markdown, .markdown_inline => null,
    };
}

/// Runs `kind` on the text tab `tab`'s file.
pub fn run(fr: *Frame, kind: Kind, tab: u64) Allocator.Error!void {
    const t = fr.textTab(tab) orelse return;
    const d = fr.documents.find(t.expr) orelse return;
    const gpa = fr.documents.gpa;
    const buf = &d.buf;
    const done = (switch (kind) {
        .toggle_comment => lines.toggleComment(gpa, buf, commentPrefix(d.path) orelse return fr.setStatus("No line comment is known for this file")),
        .move_lines_up => lines.move(gpa, buf, false),
        .move_lines_down => lines.move(gpa, buf, true),
        .duplicate_lines => if (lines.duplicate(gpa, buf)) true else |err| err,
        .sort_lines => lines.sort(gpa, buf),
        .upper_case => lines.changeCase(gpa, buf, .upper),
        .lower_case => lines.changeCase(gpa, buf, .lower),
        .align_cursors => cursors.alignCursors(gpa, buf, try whitespace.tabWidth(fr)),
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.RangeOutsideText, error.RangesOverlap => std.debug.panic("a line command's edit was out of order: {t}", .{err}),
    };
    if (done) (try fr.panel_frame.states.get(text_view.TabState, t.id)).ed.contain_cursor = true;
}
