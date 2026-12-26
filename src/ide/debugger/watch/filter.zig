//! The query row of a watch table's tab: Search (Ctrl+F) opens it, and as
//! it is typed the table shows only the rows its text matches; Return
//! gives the rows the keyboard, Escape empties and closes it. A command
//! that asks for text (Add Breakpoint) takes it there too. After the
//! query row of `rd_view_ui` (`src/raddbg/raddbg_core.c`), whose input is
//! the watch view's filter (`rd_view_query_input`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const ui = @import("../../../ui/__root__.zig");
const query_bar = @import("../../query_bar.zig");
const Offers = @import("../Offers.zig");
const Frame = @import("../../Frame.zig");

const core = ui.core;
const Context = ui.panels.View.Context;

/// A tab's filter, in its table's state (a tab has one state).
pub const State = struct {
    query: query_bar.Query = .{},

    /// What the rows are filtered by: the row's text while it searches.
    pub fn text(self: *const State) []const u8 {
        return if (self.query.open and self.query.kind == .search) self.query.text() else "";
    }
};

/// Opens the row of `st`, or closes it where it is open and has the keyboard.
pub fn open(st: *State) void {
    st.query.begin(.search, st.text());
}

/// The row, while it is open, at the top of `ctx`'s tab; its height.
pub fn build(ctx: Context, fr: *Frame, st: *State) core.Error!f32 {
    const q = &st.query;
    if (!q.open or ctx.preview) return 0;
    const s = ctx.ui;
    const h = s.topPxHeight();
    _ = try s.push(.focus_active, .on);
    if (s.isFocusActive() and !q.contents_focused) fr.text_edit_mode = true;
    _ = s.pop(.focus_active);
    switch (try query_bar.build(s, q, .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = ctx.rect.size().x, .y = h } }, fr.fonts.main, fr.fonts.code)) {
        .none, .changed => {},
        .accepted => if (q.kind == .search) {
            q.contents_focused = true;
        } else {
            try fr.queue.push(@tagName(q.kind), .{ .string = q.text(), .tab = ctx.tab.id });
            q.close();
        },
        .canceled => {
            q.edit = .{ .buffer = &q.input };
            q.close();
        },
    }
    try Offers.query(fr, s, ctx.tab.id, q);
    _ = try s.spacer(.px(h, 1));
    return h;
}
