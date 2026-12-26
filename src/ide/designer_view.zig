//! The designer view: the form whose file a tab names, on its design
//! surface. The surface is a window of its own, which the window places
//! over the view's rectangle each frame (`Frame.placements`); the view
//! only says where. Its tab is titled by the file's name, marked while
//! the form is not saved.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const design_commands = @import("design_commands.zig");
const query_bar = @import("query_bar.zig");
const text_view = @import("text_view.zig");
const Design = @import("../designer/Design.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;

pub const name = "designer";

fn frameOf(user: ?*anyopaque) ?*Frame {
    const p = user orelse return null;
    return @ptrCast(@alignCast(p));
}

/// The tab's title: the file's name, with a star while the form is not saved.
pub fn title(arena: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8 {
    if (tab.expr.len == 0) return "Designer";
    const base = std.Io.Dir.path.basename(tab.expr);
    const fr = frameOf(user) orelse return base;
    const entry = fr.designs.find(tab.expr) orelse return base;
    const changed = switch (entry.opened) {
        .design => |*d| d.dirty(),
        .failed => false,
    };
    return if (changed) std.mem.concat(arena, u8, &.{ base, " *" }) else base;
}

/// A designer tab's state: the query of its commands that take a path.
pub const TabState = struct {
    query: query_bar.Query = .{},
};

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx.user) orelse return;
    const st = try ctx.state(TabState);
    const q = &st.query;
    const row_h = if (q.open and !ctx.preview) s.topPxHeight() else 0;
    // the query has the keyboard unless the surface was pressed since it opened
    const query_focused = q.open and !q.contents_focused;
    var focused = false;
    {
        _ = try s.push(.focus_active, .on);
        defer _ = s.pop(.focus_active);
        focused = s.isFocusActive();
        if (focused) {
            fr.last_design_tab = ctx.tab.id;
            fr.undo_tree_design = true;
            fr.last_text_panel = ctx.tab.panel.id;
            if (query_focused) fr.text_edit_mode = true;
        }
    }
    if (row_h > 0) {
        const outcome = try query_bar.build(s, q, .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = ctx.rect.size().x, .y = row_h } }, fr.fonts.main, fr.fonts.code);
        try answer(fr, ctx.tab, q, outcome);
    }
    if (ctx.tab.expr.len == 0) return text_view.message(ctx, "No form is open in this tab.");
    const io = fr.io orelse return text_view.message(ctx, "No file can be read here.");
    const entry = try fr.designs.open(io, ctx.tab.expr);
    const d = switch (entry.opened) {
        .design => |*d| d,
        .failed => |why| return text_view.message(ctx, why),
    };
    // text that gives no form shows why, with the surface hidden, until it gives one again
    if (try d.broken(s.buildArena())) |why| return text_view.message(ctx, why);
    // a window cannot be drawn into the tooltip of a tab dragged
    if (ctx.preview) return text_view.message(ctx, d.session.current().title);
    if (focused and !query_focused) try takeEvents(s, fr, d);
    // a press on the surface focuses the panel, as one on a view does, and
    // gives the surface the keyboard; an open menu closes, as by
    // any press beside it
    if (d.pressed) {
        d.pressed = false;
        s.ctxMenuClose();
        s.is_animating = true;
        q.contents_focused = true;
        try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    }
    // a double click goes to the handler of the control's event
    if (d.handler_asked) {
        d.handler_asked = false;
        try fr.queue.push("goto_event_handler", .{ .tab = ctx.tab.id });
    }
    var rect = ctx.rect;
    rect.min.y = @min(rect.max.y, rect.min.y + row_h);
    try fr.placements.append(fr.panel_frame.gpa, .{ .design = d, .rect = rect });
}

/// Does what the query's row asked: the command it was opened for, with
/// the path typed.
fn answer(fr: *Frame, tab: *const Tab, q: *query_bar.Query, outcome: query_bar.Outcome) core.Error!void {
    switch (outcome) {
        .none, .changed => {},
        .canceled => q.close(),
        .accepted => {
            try fr.queue.push(@tagName(q.kind), .{ .tab = tab.id, .string = q.text() });
            q.close();
        },
    }
}

/// Applies the editing commands' events to the form (`design_commands.apply`).
fn takeEvents(s: *core.State, fr: *Frame, d: *Design) core.Error!void {
    var it: ?*core.EventNode = null;
    while (s.nextEvent(it)) |n| {
        it = n;
        const effect = try design_commands.apply(s.buildArena(), d, &n.v);
        if (!effect.took) continue;
        s.eatEvent(n);
        if (effect.copy) |text| s.output.clipboard_text = text;
        if (effect.why) |why| fr.setStatus(why);
    }
}
