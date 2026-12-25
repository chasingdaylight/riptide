//! The Output view: what the project's build writes (`output.zig`), in a
//! read-only editor that follows the text as it comes while its cursor is
//! at the end, as the RAD Debugger shows its output in a code view (the
//! `output` view, `src/raddbg/raddbg.mdesk`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools). The places
//! in files its lines name are links: colored, and a click on one, or
//! Return with the cursor in it, goes there (`find_code_location`).

const std = @import("std");
const rstd = @import("rstd");
const locations = @import("../project/locations.zig");
const ui = @import("../ui/__root__.zig");
const text_view = @import("text_view.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const Context = ui.panels.View.Context;
const text = rstd.text;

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
    const params: ui.editor.Params = .{
        .font = fr.fonts.code,
        .font_size = s.top(.font_size),
        .read_only = true,
        .highlighter = .{ .ctx = fr, .spans = links },
    };
    const r = try ui.editor.build(s, buf, &st.ed, ctx.rect.size(), params, key);
    if (r.pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    _ = try s.push(.focus_active, .on);
    const accepted = s.isFocusActive() and s.slotPress(.accept);
    _ = s.pop(.focus_active);
    const sel = buf.primarySelection();
    if (!(accepted or (r.clicked and sel.range().len() == 0))) return;
    const at = try locationAt(fr, s.buildArena(), buf, sel.cursor) orelse return;
    try fr.queue.push("find_code_location", .{ .string = at });
}

/// The place in a file the text names at byte `off`, as
/// `find_code_location` takes it, its path made absolute against the
/// build's folder, in `arena`.
pub fn locationAt(fr: *Frame, arena: Allocator, buf: *const text.Buffer, off: u64) Allocator.Error!?[]const u8 {
    const line = buf.lineRange(buf.lineOf(off));
    const l = (try locations.at(arena, try buf.slice(arena, line), @intCast(off - line.min))) orelse return null;
    const root = if (fr.projects.current) |*pr| pr.root else "";
    const path = if (root.len == 0 or std.Io.Dir.path.isAbsolute(l.path)) l.path else try std.Io.Dir.path.resolveAlloc(arena, &.{ root, l.path });
    return try arena.print("{s}:{d}:{d}", .{ path, l.line, l.column });
}

/// The spans of the places in files in `range`, in the symbols' color.
fn links(_: *anyopaque, arena: Allocator, buf: *const text.Buffer, range: text.Range) Allocator.Error![]const ui.editor.Span {
    var out: std.ArrayList(ui.editor.Span) = .empty;
    var row = buf.lineOf(range.min);
    while (row < buf.lineCount()) : (row += 1) {
        const line = buf.lineRange(row);
        if (line.min >= range.max) break;
        for (try locations.find(arena, try buf.slice(arena, line))) |l| {
            try out.append(arena, .{ .range = .{ .min = line.min + l.min, .max = line.min + l.max }, .color = .symbol });
        }
    }
    return out.items;
}
