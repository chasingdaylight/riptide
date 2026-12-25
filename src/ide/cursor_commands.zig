//! The keyboard's ways to several cursors in a text tab, as VS Code binds
//! them (emanspeaks, 2026-12-22; #308): a cursor added above or below each
//! (Ctrl+Alt+Up, Ctrl+Alt+Down), and a column selection made and grown by
//! a row or a column (Ctrl+Shift+Alt and the arrows), on rstd's
//! `text.cursors`.

const std = @import("std");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const whitespace = @import("whitespace.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const cursors = @import("rstd").text.cursors;

pub const Kind = enum { add_cursor_above, add_cursor_below, column_select_up, column_select_down, column_select_left, column_select_right };

pub const specs = [_]Spec{
    .{ .name = "add_cursor_above", .display_name = "Add Cursor Above", .description = "Adds a cursor on the line above each cursor.", .search_tags = "cursors,carets,multiple" },
    .{ .name = "add_cursor_below", .display_name = "Add Cursor Below", .description = "Adds a cursor on the line below each cursor.", .search_tags = "cursors,carets,multiple" },
    .{ .name = "column_select_up", .display_name = "Column Select Up", .description = "Grows the column selection up by a line.", .search_tags = "cursors,box,block,rectangle,columns" },
    .{ .name = "column_select_down", .display_name = "Column Select Down", .description = "Grows the column selection down by a line.", .search_tags = "cursors,box,block,rectangle,columns" },
    .{ .name = "column_select_left", .display_name = "Column Select Left", .description = "Grows the column selection left by a column.", .search_tags = "cursors,box,block,rectangle,columns" },
    .{ .name = "column_select_right", .display_name = "Column Select Right", .description = "Grows the column selection right by a column.", .search_tags = "cursors,box,block,rectangle,columns" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// Runs `kind` on the text tab `tab`'s file. A column selection goes on
/// from the last one while the selections are those it made, and else
/// begins at the primary selection.
pub fn run(fr: *Frame, kind: Kind, tab: u64) Allocator.Error!void {
    const t = fr.textTab(tab) orelse return;
    const d = fr.documents.find(t.expr) orelse return;
    const gpa = fr.documents.gpa;
    const buf = &d.buf;
    const st = try fr.panel_frame.states.get(text_view.TabState, t.id);
    const width = try whitespace.tabWidth(fr);
    const move: cursors.ColumnMove = switch (kind) {
        .add_cursor_above, .add_cursor_below => {
            if (try cursors.addCursors(gpa, buf, kind == .add_cursor_below, width)) st.ed.contain_cursor = true;
            return;
        },
        .column_select_up => .up,
        .column_select_down => .down,
        .column_select_left => .left,
        .column_select_right => .right,
    };
    var mode = st.column orelse cursors.ColumnMode.start(buf, width);
    if (!mode.holds(buf)) mode = .start(buf, width);
    try mode.step(gpa, buf, move, width);
    st.column = mode;
    st.ed.contain_cursor = true;
}
