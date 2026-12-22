//! The designer view: the form whose file a tab names, on its design
//! surface. The surface is a window of its own, which the window places
//! over the view's rectangle each frame (`Frame.placements`); the view
//! only says where. Its tab is titled by the file's name, marked while
//! the form is not saved.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const design_commands = @import("design_commands.zig");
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
        .design => |*d| d.session.dirty(),
        .failed => false,
    };
    return if (changed) std.mem.concat(arena, u8, &.{ base, " *" }) else base;
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx.user) orelse return;
    if (ctx.tab.expr.len == 0) return text_view.message(ctx, "No form is open in this tab.");
    const io = fr.io orelse return text_view.message(ctx, "No file can be read here.");
    const entry = try fr.designs.open(io, ctx.tab.expr);
    const d = switch (entry.opened) {
        .design => |*d| d,
        .failed => |why| return text_view.message(ctx, why),
    };
    // a window cannot be drawn into the tooltip of a tab dragged
    if (ctx.preview) return text_view.message(ctx, d.session.current().title);
    {
        _ = try s.push(.focus_active, .on);
        defer _ = s.pop(.focus_active);
        if (s.isFocusActive()) {
            fr.last_design_tab = ctx.tab.id;
            fr.last_text_panel = ctx.tab.panel.id;
            try takeEvents(s, fr, d);
        }
    }
    // a press on the surface focuses the panel, as one on a view does
    if (d.pressed) {
        d.pressed = false;
        try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    }
    try fr.placements.append(fr.panel_frame.gpa, .{ .design = d, .rect = ctx.rect });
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
