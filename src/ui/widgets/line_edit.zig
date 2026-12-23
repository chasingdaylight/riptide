//! The line edit: one line of text the caller keeps, shown as a label until
//! it is double-clicked or accepted, then edited with the keyboard's text
//! operations and selected with the mouse, until accepted again.
//!
//! After `UI_LineEditDrawData`, `ui_line_edit_draw` and `ui_line_edit`
//! (`src/ui/ui_basic_widgets.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rgl = @import("rstd").rgl;
const basic = @import("basic.zig");
const core = @import("../core/__root__.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const Box = core.Box;
const Bucket = rgl.drawlist.Bucket;
const Key = core.Key;
const Signal = core.Signal;
const State = core.State;
const ef = core.event_flag;
const flag = core.box_flag;
const fnt = rgl.font.cache;
const sf = core.signal_flag;

/// What the caller keeps of a line edit from frame to frame: the text,
/// as long as `buffer` allows, and the cursor and mark, byte offsets in it.
pub const Edit = struct {
    buffer: []u8,
    len: usize = 0,
    cursor: u64 = 0,
    mark: u64 = 0,

    pub fn text(self: *const Edit) []const u8 {
        return self.buffer[0..self.len];
    }
};

/// `UI_LineEditDrawData`; the state is read when the box is drawn, as the
/// reference reads its global one.
const DrawData = struct {
    ui: *State,
    edited_string: []const u8,
    cursor: u64,
    mark: u64,
    trail: bool,
};

/// The width of `s`; 0 without a font cache or a font.
fn width(cache: ?*fnt.Cache, font: ?fnt.Tag, size: f32, tab_size: f32, s: []const u8) fnt.Error!f32 {
    const c = cache orelse return 0;
    const f = font orelse return 0;
    return (try c.dimFromString(f, size, 0, tab_size, s)).x;
}

fn prefix(s: []const u8, n: u64) []const u8 {
    return s[0..@intCast(@min(n, s.len))];
}

/// The cursor, the selection and the cursor's trail, at the text of the
/// box; as tall as the line edit's parent (`ui_line_edit_draw`). The
/// reference takes the parent of the line edit, not the line edit, and the
/// top font size when it draws, not the box's: both are kept.
fn draw(box: *Box, bucket: *Bucket, arena: Allocator, user_data: ?*anyopaque) fnt.Error!void {
    const d: *const DrawData = @ptrCast(@alignCast(user_data orelse return));
    const ui = d.ui;
    const outer = (box.parent orelse return).parent orelse return;
    var cursor_color = try ui.colorFromTagsKeyName(box.tags_key, "cursor");
    cursor_color.a *= outer.focus_active_t;
    var select_color = try ui.colorFromTagsKeyName(box.tags_key, "selection");
    select_color.a *= outer.focus_active_t * 0.2 + 0.8;
    var trail_color = cursor_color;
    trail_color.a *= 0.25;
    const top_size = ui.top(.font_size);
    const tp = box.textPosition(ui.font_cache);
    const s = d.edited_string;
    const cursor_px = try width(ui.font_cache, box.font, box.font_size, box.tab_size, prefix(s, d.cursor));
    const animated = try ui.animate(.fromString(box.key, "cursor_off_px"), cursor_px, .{ .initial = cursor_px });
    const mark_px = try width(ui.font_cache, box.font, box.font_size, box.tab_size, prefix(s, d.mark));
    const thickness = @max(1, @floor(box.font_size / 10));
    const y0 = outer.rect.min.y + top_size * 0.5;
    const y1 = outer.rect.max.y - top_size * 0.5;
    const cursor_rect: Bounds = .{ .min = .{ .x = tp.x + cursor_px, .y = y0 }, .max = .{ .x = tp.x + cursor_px + thickness, .y = y1 } };
    const trail_rect: Bounds = .{ .min = .{ .x = tp.x + @min(cursor_px, animated), .y = y0 }, .max = .{ .x = tp.x + @max(cursor_px, animated), .y = y1 } };
    const mark_rect: Bounds = .{ .min = .{ .x = tp.x + mark_px - thickness, .y = y0 }, .max = .{ .x = tp.x + mark_px + thickness, .y = y1 } };
    _ = try bucket.rect(arena, cursor_rect.unite(mark_rect), select_color, box.font_size / 2, 0, 1);
    _ = try bucket.rect(arena, cursor_rect, cursor_color, 0, 0, 0);
    if (d.trail) {
        const inst = try bucket.rect(arena, trail_rect, trail_color, top_size * 0.2, 0, 1);
        // fainter at the end away from the cursor
        const Corner = rgl.rect.Corner;
        const faint: [2]Corner = if (cursor_px > animated) .{ .top_left, .bottom_left } else .{ .top_right, .bottom_right };
        for (faint) |c| inst.colors[@backingInt(c)].a *= 0.1;
    }
}

/// A line edit keyed by `string`, showing `pre_edit_value` (or the display
/// part of `string`) until it is focused, then `edit`'s text; a
/// double click or accept copies `pre_edit_value` into `edit`, selected,
/// and focuses it, and accept again commits (`ui_line_edit`). Text the
/// buffer cannot hold is dropped. A copy goes to the frame's clipboard
/// output. The selection is centered in the line edit's parent and the
/// text in the line edit, so give the parent, the line edit and its text
/// one height (the top `pref_height`), as the reference's callers do.
pub fn lineEdit(ui: *State, edit: *Edit, pre_edit_value: []const u8, string: []const u8) fnt.Error!Signal {
    const key: Key = .fromString(ui.activeSeedKey(), string);
    const auto_hot = ui.isKeyAutoFocusHot(key);
    const auto_active = ui.isKeyAutoFocusActive(key);
    _ = try ui.push(.focus_hot, if (auto_hot) .on else .none);
    defer _ = ui.pop(.focus_hot);
    _ = try ui.push(.focus_active, if (auto_active) .on else .none);
    defer _ = ui.pop(.focus_active);
    return keyed(ui, edit, pre_edit_value, string, key, auto_hot or auto_active);
}

/// A line edit keyed by `string` that has the focus where the caller's
/// focus stacks say so, as a cell of the RAD Debugger's watch table has
/// (`rd_cell`), editing `edit`'s text; the caller commits and cancels.
pub fn lineEditFocused(ui: *State, edit: *Edit, string: []const u8) fnt.Error!Signal {
    return keyed(ui, edit, "", string, .fromString(ui.activeSeedKey(), string), false);
}

/// Starts editing the line edit of `key` with the text `pre_edit_value`,
/// the cursor at its end, as a double click does; called while its
/// navigating parent is the one built.
pub fn beginEdit(ui: *State, edit: *Edit, pre_edit_value: []const u8, key: Key) void {
    const len = @min(edit.buffer.len, pre_edit_value.len);
    // the caller may pass its own buffer's text
    @memmove(edit.buffer[0..len], pre_edit_value[0..len]);
    edit.len = len;
    ui.setAutoFocusActiveKey(key);
    ui.killAction();
    edit.cursor = len;
    edit.mark = 0;
}

/// The line edit of `key`; `auto` where a navigating parent focuses it.
fn keyed(ui: *State, edit: *Edit, pre_edit_value: []const u8, string: []const u8, key: Key, auto: bool) fnt.Error!Signal {
    const arena = ui.buildArena();
    const focus_active = ui.isFocusActive();
    const focus_active_disabled = !focus_active and ui.top(.focus_active) == .on;

    _ = try ui.setNext(.hover_cursor, if (focus_active) .i_bar else .pointer);
    var flags = flag.draw_background | flag.draw_border | flag.mouse_clickable | flag.click_to_focus | flag.draw_hot_effects;
    if (auto) flags |= flag.keyboard_clickable;
    if (focus_active or focus_active_disabled) flags |= flag.clip | flag.allow_overflow_x | flag.view_clamp;
    const box = try ui.buildBoxFromKey(flags, key);

    // the events a single line takes
    if (focus_active) {
        var it: ?*core.EventNode = null;
        while (ui.nextEvent(it)) |n| {
            it = n;
            const evt = &n.v;
            if ((evt.kind != .edit and evt.kind != .navigate and evt.kind != .text) or evt.delta_2s32.y != 0) continue;
            const s = edit.text();
            const op = try core.singleLineTxtOpFromEvent(arena, evt, s, .{ .min = 0, .max = s.len }, edit.cursor, edit.mark);
            // copied before the replace overwrites it, unlike the reference
            if (evt.flags & ef.copy != 0) ui.output.clipboard_text = try arena.dupe(u8, op.copy);
            if (op.range.min != op.range.max or op.replace.len != 0) {
                const new = try core.pushStringReplaceRange(arena, s, op.range, op.replace);
                const len = @min(edit.buffer.len, new.len);
                @memcpy(edit.buffer[0..len], new[0..len]);
                edit.len = len;
            }
            edit.cursor = op.cursor;
            edit.mark = op.mark;
            ui.eatEvent(n);
        }
    }

    // the label, or the text being edited
    var mouse_off: usize = 0;
    var cursor_off: f32 = 0;
    {
        _ = try ui.push(.parent, box);
        defer _ = ui.pop(.parent);
        const s = edit.text();
        if (!focus_active and !focus_active_disabled) {
            _ = try basic.label(ui, if (pre_edit_value.len != 0) pre_edit_value else core.displayPart(string));
        } else {
            const font = ui.top(.font);
            const font_size = ui.top(.font_size);
            const tab = ui.top(.tab_size);
            const total = try width(ui.font_cache, font, font_size, tab, s);
            _ = try ui.setNext(.pref_width, .px(total + font_size * 5, 1));
            const text_box = try ui.buildBoxFromString(flag.draw_text | flag.disable_text_trunc, "###editstr");
            const data = try arena.create(DrawData);
            data.* = .{ .ui = ui, .edited_string = try arena.dupe(u8, s), .cursor = edit.cursor, .mark = edit.mark, .trail = true };
            try ui.equipDisplayString(text_box, s);
            ui.equipCustomDraw(text_box, draw, data);
            mouse_off = try ui.charPosFromXy(text_box, ui.mouse);
            cursor_off = try width(ui.font_cache, font, font_size, tab, prefix(s, edit.cursor));
        }
    }

    var sig = ui.signalFromBox(box);
    if (!focus_active and sig.f & (sf.left_double_clicked | sf.keyboard_pressed) != 0) beginEdit(ui, edit, pre_edit_value, key);
    if (focus_active and sig.f & sf.keyboard_pressed != 0) {
        ui.setAutoFocusActiveKey(.zero);
        sig.f |= sf.commit;
    }
    if (focus_active and sig.dragging()) {
        if (sig.pressed()) edit.mark = mouse_off;
        edit.cursor = mouse_off;
    }

    // the view follows the cursor, with two ems either side
    const size = ui.top(.font_size);
    const cursor_min = @max(0, cursor_off - size * 2);
    const cursor_max = @max(0, cursor_off + size * 2);
    const visible_min = box.view_off_target.x;
    const visible_max = visible_min + box.rect.size().x;
    box.view_off_target.x += @min(cursor_min - visible_min, 0) + @max(cursor_max - visible_max, 0);
    return sig;
}
