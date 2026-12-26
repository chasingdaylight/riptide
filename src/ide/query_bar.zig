//! A view's query: a row above a text tab's text that takes a search, a
//! line number, a replacement or a path for a command, or above a
//! designer's surface or the Files view's rows (a filter, a name), as the
//! RAD Debugger's views take their commands' input.
//!
//! After the "query extension" of `rd_view_ui` and the opening of a view's
//! query in `rd_frame` (`src/raddbg/raddbg_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools; without its
//! animation, icons and autocompletion.

const std = @import("std");
const ui = @import("../ui/__root__.zig");

const Bounds = core.Bounds;
const core = ui.core;
const flag = core.box_flag;
const fnt = @import("rstd").rgl.font.cache;
const widgets = ui.widgets;

/// The commands that take a query.
pub const Kind = enum {
    search,
    search_backwards,
    goto_line,
    replace,
    open,
    open_project,
    save_as,
    new_form,
    rename,
    filter,
    rename_file,
    new_file,
    new_folder,
    find_in_files,
    replace_in_files,
    find_include,
    find_exclude,
    new_project,
    new_minimal_project,
    add_target,
    add_breakpoint,
    goto_address,
    find_in_memory,
    open_crash_dump,
    open_crash_dump_in_engine,
    write_crash_dump,
    return_from_frame_with_value,

    pub fn displayName(self: Kind) []const u8 {
        return switch (self) {
            .search => "Search",
            .search_backwards => "Search Backwards",
            .goto_line => "Go To Line",
            .replace, .replace_in_files => "Replace With",
            .open => "Open",
            .open_project => "Open Project",
            .save_as => "Save As",
            .new_form => "New Form",
            .rename, .rename_file => "Rename To",
            .filter => "Filter",
            .new_file => "New File",
            .new_folder => "New Folder",
            .find_in_files => "Find in Files",
            .find_include => "Include",
            .find_exclude => "Exclude",
            .new_project => "New Project",
            .new_minimal_project => "New Minimal Project",
            .add_target => "Add Target",
            .add_breakpoint => "Add Breakpoint",
            .goto_address => "Go To Address",
            .find_in_memory => "Find in Memory",
            .open_crash_dump => "Open Crash Dump",
            .open_crash_dump_in_engine => "Open Crash Dump with RIPTIDE's Engine",
            .write_crash_dump => "Write Crash Dump",
            .return_from_frame_with_value => "Return Value",
        };
    }

    pub fn isSearch(self: Kind) bool {
        return self == .search or self == .search_backwards;
    }

    /// Whether it is asked for with the project's folder there already.
    pub fn startsInFolder(self: Kind) bool {
        return self != .return_from_frame_with_value;
    }

    pub fn isPath(self: Kind) bool {
        return switch (self) {
            .open, .open_project, .save_as, .new_form, .filter, .rename_file, .new_file, .new_folder, .find_include, .find_exclude, .new_project, .new_minimal_project, .add_target, .open_crash_dump, .open_crash_dump_in_engine, .write_crash_dump => true,
            .search, .search_backwards, .goto_line, .replace, .rename, .find_in_files, .replace_in_files, .add_breakpoint, .goto_address, .find_in_memory, .return_from_frame_with_value => false,
        };
    }
};

/// What a row gave this frame.
pub const Outcome = enum { none, changed, accepted, canceled };

const cap = 1024;

pub const Query = struct {
    open: bool = false,
    kind: Kind = .search,
    /// The text has the keyboard while the row is open.
    contents_focused: bool = false,
    input: [cap]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    /// Where the edit was in the last frame.
    edit_rect: Bounds = .{},
    /// The text last searched for, which find_next and find_prev find.
    needle_buf: [cap]u8 = undefined,
    needle_len: usize = 0,
    /// The text last replaced with.
    with_buf: [cap]u8 = undefined,
    with_len: usize = 0,

    pub fn text(self: *const Query) []const u8 {
        return self.input[0..self.edit.len];
    }

    pub fn needle(self: *const Query) []const u8 {
        return self.needle_buf[0..self.needle_len];
    }

    pub fn with(self: *const Query) []const u8 {
        return self.with_buf[0..self.with_len];
    }

    /// Opens the row for `kind` with `initial` selected; the same kind
    /// again closes it (`rd_frame`'s query opening).
    pub fn begin(self: *Query, kind: Kind, initial: []const u8) void {
        if (self.open and self.kind == kind and !self.contents_focused) {
            self.close();
            return;
        }
        const n = @min(initial.len, cap);
        @memmove(self.input[0..n], initial[0..n]);
        self.edit = .{ .buffer = &self.input, .len = n, .cursor = n, .mark = 0 };
        self.open = true;
        self.kind = kind;
        self.contents_focused = false;
    }

    pub fn close(self: *Query) void {
        self.open = false;
        self.contents_focused = false;
    }

    /// Keeps the row's text as the search's needle.
    pub fn keepNeedle(self: *Query) void {
        const t = self.text();
        @memcpy(self.needle_buf[0..t.len], t);
        self.needle_len = t.len;
    }

    /// Keeps the row's text as the replacement.
    pub fn keepWith(self: *Query) void {
        const t = self.text();
        @memcpy(self.with_buf[0..t.len], t);
        self.with_len = t.len;
    }
};

/// Builds the row in `rect`: the command's name and a line edit, which has
/// the focus unless the text does. Return accepts and Escape cancels while
/// it has it; a press on it gives it the focus back.
pub fn build(s: *core.State, q: *Query, rect: Bounds, main_font: fnt.Tag, code_font: fnt.Tag) core.Error!Outcome {
    q.edit.buffer = &q.input;
    const focus: core.FocusKind = if (q.contents_focused) .off else .on;
    _ = try s.push(.focus_hot, focus);
    _ = try s.push(.focus_active, focus);
    defer {
        _ = s.pop(.focus_active);
        _ = s.pop(.focus_hot);
    }
    const has_focus = s.isFocusActive();
    var outcome: Outcome = .none;
    if (has_focus and s.slotPress(.accept)) outcome = .accepted;
    if (has_focus and s.slotPress(.cancel)) outcome = .canceled;

    _ = try s.setNextRect(rect);
    const row = try s.buildBoxFromString(flag.draw_border | flag.draw_drop_shadow | flag.draw_background | flag.clickable, "###query");
    {
        _ = try s.push(.parent, row);
        defer _ = s.pop(.parent);
        _ = try s.push(.pref_height, .pct(1, 0));
        defer _ = s.pop(.pref_height);
        _ = try s.push(.flags, flag.disable_focus_overlay | flag.disable_focus_border);
        defer _ = s.pop(.flags);
        {
            _ = try s.pushTag("weak");
            defer _ = s.popTag();
            _ = try s.spacer(s.em(0.5, 1));
            _ = try s.setNext(.font, main_font);
            _ = try s.setNext(.font_size, s.top(.font_size) * 0.85);
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            _ = try widgets.label(s, q.kind.displayName());
            _ = try s.spacer(s.em(0.5, 1));
        }
        const edit_string = "###query_edit";
        const key: core.Key = .fromString(s.activeSeedKey(), edit_string);
        row.default_nav_focus_active_key = key;
        row.default_nav_focus_next_active_key = key;
        _ = try s.push(.font, if (q.kind.isPath()) main_font else code_font);
        defer _ = s.pop(.font);
        _ = try s.setNext(.pref_width, .pct(1, 0));
        const before = try s.buildArena().dupe(u8, q.text());
        const sig = try widgets.lineEdit(s, &q.edit, "", edit_string);
        q.edit_rect = sig.box.rect;
        if (sig.pressed()) q.contents_focused = false;
        if (outcome == .none and !std.mem.eql(u8, before, q.text())) outcome = .changed;
    }
    if (s.signalFromBox(row).pressed()) q.contents_focused = false;
    return outcome;
}
