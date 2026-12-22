//! The Output view: what the project's build writes (`output.zig`), in a
//! read-only editor that follows the text as it comes while its cursor is
//! at the end, as the RAD Debugger shows its output in a code view (the
//! `output` view, `src/raddbg/raddbg.mdesk`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools).

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const text_view = @import("text_view.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const Context = ui.panels.View.Context;

pub const name = "output";

pub const TabState = struct {
    ed: ui.editor.State = .{},
    /// The buffer's version last shown.
    version: u64 = 0,
    /// The build's run last shown, by its count.
    runs: u64 = 0,
};

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const st = try ctx.state(TabState);
    const buf = &fr.output.buf;
    if (buf.len() == 0) return text_view.message(ctx, "Nothing has been built yet.");
    // a new run, or the text cleared, shows from the top
    if (fr.output.runs != st.runs) {
        st.runs = fr.output.runs;
        st.ed.scroll = .{};
        st.ed.contain_cursor = true;
    }
    // the view follows the text while the cursor is at its end
    if (buf.version != st.version) {
        st.version = buf.version;
        if (buf.primarySelection().cursor == buf.len()) st.ed.contain_cursor = true;
    }
    const key = try s.buildArena().print("output_{d}", .{ctx.tab.id});
    const params: ui.editor.Params = .{ .font = fr.fonts.code, .font_size = s.top(.font_size), .read_only = true };
    const r = try ui.editor.build(s, buf, &st.ed, ctx.rect.size(), params, key);
    if (r.pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
}
