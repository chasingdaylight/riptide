//! What the Agent view's parts share (#467): each tab's state, what a
//! row's button asks, and the labels and buttons of a row.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");

const hunks = @import("hunks.zig");
const Proposals = @import("../Proposals.zig");

const core = ui.core;
const widgets = ui.widgets;

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
    edit_buf: [4096]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    prompt_buf: [4096]u8 = undefined,
    prompt_len: usize = 0,
    /// The rows at the last build, and whether the view was at their end.
    seen_rows: i64 = 0,
    at_end: bool = true,
    show_log: bool = false,
    /// The thoughts unfolded, by their message's index.
    unfolded: [64]usize = undefined,
    unfolded_len: usize = 0,
    /// Whether the view had the focus at the last build, and whether the
    /// prompt is to start editing once it is shown, as focus arrived.
    was_focused: bool = false,
    last_build: u64 = 0,
    begin_edit: bool = false,
    /// Whether the prompt was typed into at the last build.
    editing: bool = false,
    /// Set where the prompt's text was changed for the user, who goes on
    /// typing at its end.
    retype: bool = false,
};

/// What a row's button asks, done after the rows are built.
pub const Action = union(enum) {
    start: []const u8,
    /// The tab's last session continued (#536).
    again,
    login: usize,
    retry,
    cancel,
    restart,
    toggle_log,
    choose: struct { tool: []const u8, option: []const u8 },
    /// A hunk of a tool call's edit, or the whole of it (#525), decided.
    decide: struct { tool: []const u8, hunk: ?hunks.Hunk = null, what: Proposals.Choice },
    unfold: usize,
    prompt,
    open: struct { path: []const u8, line: u32 },
    /// The clipboard's image attached, by a paste (#535).
    paste_image,
    /// An attachment of the prompt removed, by index.
    detach: usize,
    /// An option clicked (#537), by its ID.
    set_option: []const u8,
    /// The prompt completed to a slash command (#538), by its index.
    complete: usize,
    /// A tab shown, by its ID.
    show_tab: u64,
};

pub const Outcome = struct { pressed: bool = false, editing: bool = false, action: ?Action = null };

/// Puts `text` in the prompt, for the user to go on typing.
pub fn setPrompt(st: *TabState, text: []const u8) void {
    st.prompt_len = @min(text.len, st.prompt_buf.len);
    @memcpy(st.prompt_buf[0..st.prompt_len], text[0..st.prompt_len]);
    st.retype = true;
}

/// A label filling what is left of the row.
pub fn fill(s: *core.State, text: []const u8) core.Error!void {
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try widgets.label(s, text);
}

/// A button labeled `label`, keyed by `key`, the tab and `n`; whether it
/// was clicked.
pub fn button(s: *core.State, label: []const u8, key: []const u8, tab: u64, n: usize) core.Error!bool {
    _ = try s.setNext(.pref_width, .textDim(1, 1));
    const sig = try widgets.button(s, try s.buildArena().print("{s}###{s}_{d}_{d}", .{ label, key, tab, n }));
    return sig.clicked();
}
