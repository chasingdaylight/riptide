//! The Memory view's bars: above the rows, the cursor's address, edited in
//! place, then the selection read as integers and floats of each size,
//! then the columns' numbers; below them, the annotations at the cursor
//! and the size of the selection. Ported from "build address bar", "build
//! peekbar", "build header" and "build footer" of
//! `RD_VIEW_UI_FUNCTION_DEF(memory)` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! A peek reads the selection's address in the process, where the
//! reference adds its offset to the view's expression.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const annotations = @import("annotations.zig");
const settings = @import("settings.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const draw = rstd.rgl.drawlist;
const viz = eval.viz.core;

/// The sizes the bars are built at.
pub const Dims = struct {
    font: rstd.rgl.font.cache.Tag,
    /// The tab's font size, and the cells' (zoomed).
    tab_fs: f32,
    cell_fs: f32,
    bar_h: f32,
    row_h: f32,
    cell_w: f32,
    glyph_w: f32,
    /// An address's digits: 16, or 8 of a 32-bit program's.
    addr_digits: u8,
    addr_w: f32,
};

/// A row of `h` pixels across the view.
fn barBegin(s: *core.State, h: f32, flags: core.BoxFlags, key: []const u8) core.Error!*core.Box {
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .px(h, 1));
    _ = try s.setNext(.child_layout_axis, .x);
    const box = try s.buildBoxFromString(flags | flag.draw_background, key);
    _ = try s.push(.parent, box);
    return box;
}

/// The address bar: its label and the cursor's address, `edit`'s text
/// while `editing`; the edit's signal. The caller commits and cancels.
pub fn address(s: *core.State, d: Dims, edit: *widgets.Edit, editing: bool, cursor_text: []const u8) core.Error!core.Signal {
    _ = try barBegin(s, d.bar_h, flag.draw_side_bottom, "###addrbar");
    defer _ = s.pop(.parent);
    _ = try s.setNext(.pref_width, .textDim(10, 1));
    _ = try s.setNextTag("weak");
    _ = try s.setNext(.text_alignment, .center);
    _ = try widgets.label(s, "Cursor Address");
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.font, d.font);
    const focus: core.FocusKind = if (editing) .on else .off;
    _ = try s.push(.focus_hot, focus);
    defer _ = s.pop(.focus_hot);
    _ = try s.push(.focus_active, focus);
    defer _ = s.pop(.focus_active);
    return widgets.lineEditFocused(s, edit, try s.buildArena().print("{s}###cursor_addr", .{cursor_text}));
}

/// The types the selection is read as: what the settings ask for.
fn peekTypes(a: Allocator, set: settings.Settings) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (set.peek_as_unsigned) try out.appendSlice(a, &.{ "uint8", "uint16", "uint32", "uint64" });
    if (set.peek_as_signed) try out.appendSlice(a, &.{ "int8", "int16", "int32", "int64" });
    if (set.peek_as_float) try out.appendSlice(a, &.{ "float32", "float64" });
    return out.items;
}

/// The peek bar: each type's value of the bytes at `vaddr`.
pub fn peeks(s: *core.State, a: Allocator, c: *eval.Ctx, d: Dims, set: settings.Settings, vaddr: u64) core.Error!void {
    _ = try barBegin(s, d.bar_h, flag.clip, "###peekbar");
    defer _ = s.pop(.parent);
    _ = try s.push(.font, d.font);
    defer _ = s.pop(.font);
    const fs = d.tab_fs;
    for (try peekTypes(a, set)) |t| {
        const e = try eval.bundles.evalFromString(c, try a.print("*((({s}) *)0x{x})", .{ t, vaddr }));
        if (e.msgs.max_kind != .null) continue;
        var params: viz.StringParams = .{ .flags = viz.StringFlag.read_only_display_rules, .radix = 16 };
        const value = try eval.viz.string_iter.valueStringFromEval(c, a, &params, e, 64);
        _ = try s.setNext(.pref_width, .childrenSum(1));
        _ = try s.setNext(.child_layout_axis, .x);
        _ = try s.setNextTag("implicit");
        const box = try s.buildBoxFromPrint(flag.draw_background, "###peek_{s}", .{t});
        _ = try s.push(.parent, box);
        defer _ = s.pop(.parent);
        _ = try s.spacer(.px(fs * 0.5, 1));
        _ = try s.setNext(.pref_width, .textDim(fs * 0.25, 1));
        _ = try s.setNextTag("weak");
        _ = try widgets.label(s, t);
        _ = try s.setNext(.pref_width, .textDim(fs * 0.25, 1));
        _ = try widgets.label(s, value);
        _ = try s.spacer(.px(fs * 0.5, 1));
    }
}

/// The header: the columns' numbers, those of the selection's bytes not
/// faint.
pub fn header(s: *core.State, d: Dims, num_columns: u64, sel_last: Range, view_min: u64) core.Error!void {
    _ = try barBegin(s, d.row_h, flag.draw_side_bottom | flag.draw_side_top, "###memory_header");
    defer _ = s.pop(.parent);
    _ = try s.push(.font, d.font);
    defer _ = s.pop(.font);
    _ = try s.push(.font_size, d.cell_fs);
    defer _ = s.pop(.font_size);
    _ = try s.setNext(.pref_width, .px(d.addr_w, 1));
    _ = try widgets.label(s, "Address");
    const a = s.buildArena();
    const lo = (sel_last.min -% view_min) % num_columns;
    const hi = (sel_last.max -% view_min) % num_columns;
    for (0..@intCast(num_columns)) |col| {
        if (!(lo <= col and col <= hi)) _ = try s.setNextTag("weak");
        _ = try s.setNext(.pref_width, .px(d.cell_w, 1));
        _ = try s.setNext(.text_alignment, .center);
        _ = try widgets.label(s, try a.print("{X}", .{col}));
    }
    _ = try s.spacer(.px(d.glyph_w * 1.5, 1));
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try widgets.label(s, "ASCII");
}

/// `n` bytes as a size (`str8_from_memory_size`).
pub fn sizeText(a: Allocator, n: u64) Allocator.Error![]const u8 {
    const units = [_][]const u8{ "KB", "MB", "GB" };
    if (n < 1024) return a.print("{d} B", .{n});
    var v: f64 = @floatFromInt(n);
    var u: usize = 0;
    v /= 1024;
    while (v >= 1024 and u + 1 < units.len) : (u += 1) v /= 1024;
    return a.print("{d:.2} {s}", .{ v, units[u] });
}

/// The annotations at the cursor as the footer writes them: the outer
/// ones between slashes, each followed by the members after dots.
pub fn annotationText(a: Allocator, marks: *const annotations.Marks, vaddr: u64) Allocator.Error![]const *const annotations.Annotation {
    const ids = marks.at(vaddr);
    var out: std.ArrayList(*const annotations.Annotation) = .empty;
    var first_member = ids.len;
    while (first_member > 0 and marks.list.items[ids[first_member - 1]].dot_access) first_member -= 1;
    var i = first_member;
    while (i > 0) {
        i -= 1;
        try out.append(a, &marks.list.items[ids[i]]);
        // the members follow the innermost alone
        if (i + 1 == first_member) for (ids[first_member..]) |m| try out.append(a, &marks.list.items[m]);
    }
    return out.items;
}

/// The footer: the annotations at the cursor, and the selection's size.
pub fn footer(s: *core.State, d: Dims, marks: *const annotations.Marks, cursor: u64, selected: u64) core.Error!void {
    const a = s.buildArena();
    _ = try barBegin(s, d.bar_h, flag.draw_side_top, "###memory_footer");
    defer _ = s.pop(.parent);
    _ = try s.push(.font, d.font);
    defer _ = s.pop(.font);
    const parts = try annotationText(a, marks, cursor);
    _ = try s.pushTag("weak");
    const divider = try s.colorFromName("text");
    _ = s.popTag();
    var list: draw.FStrList = .empty;
    const params: draw.FStrParams = .{ .font = d.font, .raster_flags = s.top(.text_raster_flags), .color = divider, .size = d.tab_fs };
    for (parts, 0..) |an, i| {
        if (i != 0) try list.push(a, .{ .string = if (an.dot_access) "." else " / ", .params = params });
        if (an.tag.len != 0) _ = try s.pushTag(an.tag);
        var p = params;
        p.color = try s.colorFromName(an.color);
        if (an.tag.len != 0) _ = s.popTag();
        try list.push(a, .{ .string = an.name, .params = p });
    }
    _ = try s.setNext(.pref_width, .textDim(d.tab_fs, 1));
    const box = try s.buildBoxFromKey(flag.draw_text, .zero);
    try s.equipDisplayFstrs(box, &list);
    _ = try s.spacer(.pct(1, 0));
    _ = try s.setNext(.pref_width, .textDim(d.tab_fs, 1));
    _ = try widgets.label(s, try a.print("{s} selected", .{try sizeText(a, selected)}));
}
