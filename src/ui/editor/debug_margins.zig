//! The two margins a code slice has before its line numbers for a
//! debugger: the priority margin, with the selected thread's next line
//! (in the frame selected in its call stack, colored as unwound when that
//! is not its own), and the catchall margin, with the other threads and
//! the breakpoints; the priority margin also has the line a run goes to,
//! faint; each row's empty margin shows what a click would put there.
//!
//! After the priority and catchall margins of `rd_code_slice`
//! (`src/raddbg/raddbg_widgets.c`) and its `rd_thread_box_draw_extensions`
//! and `rd_bp_box_draw_extensions`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools, without its
//! markers of a condition and of a breakpoint for one thread.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core/__root__.zig");
const icons = @import("../icons/__root__.zig");

const Allocator = std.mem.Allocator;
const Box = core.Box;
const Bucket = rstd.rgl.drawlist.Bucket;
const FStrList = rstd.rgl.drawlist.FStrList;
const RGBA = core.RGBAf32;
const State = core.State;
const flag = core.box_flag;
const fnt = rstd.rgl.font.cache;

/// What a margin shows on a line.
pub const Mark = struct {
    /// 0-based.
    line: u64,
    kind: Kind,
    /// A breakpoint that does not stop.
    disabled: bool = false,
    /// A breakpoint with no code in the programs debugged: a ring.
    unbound: bool = false,
    /// A thread stopped by a halt, a trap or an exception.
    bad: bool = false,
    /// The thread's place in a frame unwound from its own.
    unwound: bool = false,
    /// The selected thread, in the priority margin; others are in the
    /// catchall one.
    selected: bool = true,
    /// Keys the mark's box and its animations.
    id: u64 = 0,
};

/// `run_to` is the line a run goes to, faint in the priority margin.
pub const Kind = enum { breakpoint, thread, run_to };

/// A click in a margin.
pub const Click = struct {
    /// 0-based.
    line: u64,
    /// The priority margin's, or the catchall one's.
    priority: bool,
    /// The index of the mark clicked, null for a row's empty margin.
    mark: ?usize = null,
    /// Shift was held.
    shift: bool = false,
};

/// Each margin's width: `big_glyph_advance * 3.5`, as the reference's.
pub fn width(big_glyph: f32) f32 {
    return @floor(big_glyph * 3.5);
}

pub const Params = struct {
    marks: []const Mark,
    /// The line each row shows, and which of its rows each is where lines
    /// wrap (none at all where they do not).
    rows: []const u64,
    parts: []const u32 = &.{},
    line_height: f32,
    margin_width: f32,
    float_off: f32,
    font: fnt.Tag,
    font_size: f32,
};

/// Builds the margins in the slice `top`; the click, if there was one.
pub fn build(ui: *State, top: *Box, p: Params) fnt.Error!?Click {
    const arena = ui.buildArena();
    const all_height = p.line_height * @as(f32, @floatFromInt(p.rows.len));
    var click: ?Click = null;
    const colors: Colors = .{
        .thread = try ui.colorFromName("thread_1"),
        .thread_bad = try ui.colorFromName("thread_error"),
        .thread_unwound = try ui.colorFromName("thread_unwound"),
        .thread_hint = try ui.colorFromName("thread_0"),
        .breakpoint = try ui.colorFromName("breakpoint"),
    };
    _ = try ui.push(.focus_hot, .off);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.push(.focus_active, .off);
    defer _ = ui.pop(.focus_active);
    _ = try ui.pushTag("floating");
    defer _ = ui.popTag();
    for ([_]bool{ true, false }, 0..) |priority, m| {
        _ = try ui.setNext(.fixed_x, @floor(p.float_off + p.margin_width * @as(f32, @floatFromInt(m))));
        _ = try ui.setNext(.pref_width, .px(p.margin_width, 1));
        _ = try ui.setNext(.pref_height, .px(all_height, 1));
        _ = try ui.setNext(.child_layout_axis, .y);
        const side = if (priority) 0 else flag.draw_side_right | flag.draw_side_left;
        const container = try ui.buildBoxFromString(side | flag.clickable, if (priority) "priority_margin_container" else "catchall_margin_container");
        _ = try ui.push(.parent, container);
        defer _ = ui.pop(.parent);
        _ = try ui.push(.pref_height, .px(p.line_height, 1));
        defer _ = ui.pop(.pref_height);
        _ = try ui.push(.font, p.font);
        defer _ = ui.pop(.font);
        _ = try ui.push(.font_size, p.font_size);
        defer _ = ui.pop(.font_size);
        for (p.rows, 0..) |line, i| {
            // a wrapped line's marks on its first row
            const first = p.parts.len == 0 or p.parts[i] == 0;
            _ = try ui.setNext(.background_color, .blank);
            _ = try ui.setNext(.text_alignment, .center);
            const row_flags = if (first) flag.clickable | flag.draw_active_effects | flag.draw_background | flag.draw_text else 0;
            const row = try ui.buildBoxFromPrint(row_flags, "###line_margin_{s}_{x}_{d}", .{ if (priority) "p" else "c", line, i });
            if (!first) continue;
            _ = try ui.push(.parent, row);
            var any = false;
            var run_to = false;
            for (p.marks, 0..) |mk, idx| {
                if (mk.line != line) continue;
                const here = switch (mk.kind) {
                    .thread => mk.selected == priority,
                    .breakpoint => !priority,
                    .run_to => priority,
                };
                if (!here) continue;
                if (mk.kind == .run_to) {
                    run_to = true;
                    continue;
                }
                any = true;
                if (try markBox(ui, top, p, mk, colors)) |sig| {
                    if (sig.clicked()) click = .{ .line = line, .priority = priority, .mark = idx, .shift = sig.event_flags & core.wm.modifier.shift != 0 };
                }
            }
            _ = ui.pop(.parent);
            const sig = ui.signalFromBox(row);
            if ((sig.hovering() or run_to) and !any) {
                var color = if (priority) colors.thread_hint else colors.breakpoint;
                color.a *= 0.2;
                var fs: FStrList = .empty;
                try fs.push(arena, .{ .string = icons.text(if (priority) .right_arrow else .circle_filled), .params = .{ .font = ui.iconFont() orelse p.font, .raster_flags = .{ .smooth = true }, .color = color, .size = p.font_size } });
                try ui.equipDisplayFstrs(row, &fs);
            }
            if (sig.clicked() and click == null) click = .{ .line = line, .priority = priority, .shift = sig.event_flags & core.wm.modifier.shift != 0 };
        }
    }
    return click;
}

const Colors = struct { thread: RGBA, thread_bad: RGBA, thread_unwound: RGBA, thread_hint: RGBA, breakpoint: RGBA };

/// A mark's box in its row; its signal, if it takes clicks.
fn markBox(ui: *State, top: *Box, p: Params, mk: Mark, colors: Colors) fnt.Error!?core.Signal {
    const arena = ui.buildArena();
    const d = try arena.create(MarkDraw);
    const alive = try ui.animate(try core.Key.fromPrint(arena, top.key, "alive_{t}_{d}", .{ mk.kind, mk.id }), 1, .{ .initial = 0 });
    _ = try ui.setNext(.pref_width, .pct(1, 0));
    _ = try ui.setNext(.pref_height, .pct(1, 0));
    _ = try ui.setNext(.text_alignment, .center);
    _ = try ui.setNext(.font, ui.iconFont() orelse p.font);
    _ = try ui.setNext(.font_size, p.font_size);
    _ = try ui.setNext(.text_raster_flags, .{ .smooth = true });
    switch (mk.kind) {
        .thread => {
            var color = if (mk.unwound) colors.thread_unwound else if (mk.bad) colors.thread_bad else colors.thread;
            if (!mk.selected) color.a *= 0.8;
            _ = try ui.setNext(.text_color, color);
            const box = try ui.buildBoxFromPrint(flag.disable_text_trunc | flag.clickable | flag.draw_text, "{s}###ip_{x}_{x}", .{ icons.text(.right_arrow), mk.line, mk.id });
            d.* = .{ .color = color, .alive = alive, .top_x = top.rect.min.x, .breakpoint = false, .glow = mk.selected, .font_size = p.font_size };
            ui.equipCustomDraw(box, drawMark, d);
            return ui.signalFromBox(box);
        },
        .run_to => return null,
        .breakpoint => {
            var color = colors.breakpoint;
            if (mk.disabled) color = .{ .r = color.r * 0.45, .g = color.g * 0.45, .b = color.b * 0.45, .a = color.a * 0.45 };
            _ = try ui.setNext(.text_color, color);
            const box = try ui.buildBoxFromPrint(flag.disable_text_trunc | flag.clickable | flag.draw_text, "{s}###bp_{x}", .{ icons.text(if (mk.unbound) .radio_hollow else .circle_filled), mk.id });
            d.* = .{
                .color = color,
                .alive = alive,
                .top_x = top.rect.min.x,
                .breakpoint = true,
                .glow = true,
                .font_size = p.font_size,
                .disabled = if (mk.disabled) if (ui.font_cache) |cache| .{ .cache = cache, .font = ui.iconFont() orelse p.font, .color = colors.breakpoint } else null else null,
            };
            ui.equipCustomDraw(box, drawMark, d);
            return ui.signalFromBox(box);
        },
    }
}

const MarkDraw = struct {
    color: RGBA,
    alive: f32,
    /// Where the slice begins, for the line drawn before the mark's line.
    top_x: f32,
    breakpoint: bool,
    glow: bool,
    font_size: f32,
    /// A disabled breakpoint's marker: an x in the icon font.
    disabled: ?struct { cache: *fnt.Cache, font: fnt.Tag, color: RGBA } = null,
};

/// `rd_thread_box_draw_extensions` and `rd_bp_box_draw_extensions`: a
/// line fading out across the text above the mark's line, a glow over the
/// row, and a disabled breakpoint's marker.
fn drawMark(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d: *const MarkDraw = @ptrCast(@alignCast(user_data orelse return));
    const row = if (box.parent) |pa| pa.rect else box.rect;
    const fs = d.font_size;
    const Corner = rstd.rgl.rect.Corner;
    // the line before the line
    {
        var clear = d.color;
        clear.a = 0;
        const reach: f32 = if (d.breakpoint) 250 else 260;
        const inst = try bucket.rect(arena, .{ .min = .{ .x = d.top_x, .y = row.min.y - fs * 0.125 }, .max = .{ .x = d.top_x + fs * reach * d.alive, .y = row.min.y + fs * 0.125 } }, clear, 0, 0, 1);
        inst.colors[@backingInt(Corner.top_left)] = d.color;
        inst.colors[@backingInt(Corner.bottom_left)] = d.color;
    }
    if (d.glow) {
        var weak = d.color;
        weak.a *= if (d.breakpoint) 0.3 else 0.1;
        const inst = try bucket.rect(arena, .{ .min = .{ .x = box.rect.min.x, .y = row.min.y }, .max = .{ .x = box.rect.min.x + fs * 22 * d.alive, .y = row.max.y } }, .blank, 0, 0, 1);
        inst.colors[@backingInt(Corner.top_left)] = weak;
        inst.colors[@backingInt(Corner.bottom_left)] = weak;
    }
    if (d.disabled) |x| {
        const run = try x.cache.runFromString(x.font, fs * 0.95, 0, 0, .{ .smooth = true }, icons.text(.x));
        const c = box.rect.center();
        const dim = box.rect.size();
        try bucket.textRun(arena, .{ .x = c.x + dim.x * 0.1, .y = c.y - dim.y * 0.2 }, x.color, run);
    }
}
