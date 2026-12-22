//! The text view: the file a tab names in an editor, with a bar below it
//! of the path, the cursor's line and column, and the file's line endings
//! and encoding; its tab is titled by the file's name, marked while the
//! text is not saved.
//!
//! After the `text` view (`RD_VIEW_UI_FUNCTION_DEF(text)`,
//! `src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; without its debugger parts.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const documents = @import("documents.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const core = ui.core;
const editor = ui.editor;
const flag = core.box_flag;
const fnt = @import("rstd").rgl.font.cache;
const text = @import("rstd").text;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;

pub const name = "text";

/// A text tab's own state.
pub const TabState = struct {
    ed: editor.State = .{},
    /// In points; zero for the window's.
    font_size: f32 = 0,
};

/// The document of `tab`: its file, read when first shown.
pub fn document(fr: *Frame, tab: *const Tab) documents.OpenError!*documents.Document {
    if (fr.documents.find(tab.expr)) |d| return d;
    const io = fr.io orelse return error.CannotRead;
    return fr.documents.open(io, tab.expr);
}

fn frameOf(user: ?*anyopaque) ?*Frame {
    const p = user orelse return null;
    return @ptrCast(@alignCast(p));
}

/// The tab's title: the file's name, with a star while it is not saved.
pub fn title(arena: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8 {
    if (tab.expr.len == 0) return "Text";
    const fr = frameOf(user) orelse return tab.expr;
    const docs = &fr.documents;
    const base = std.Io.Dir.path.basename(tab.expr);
    const changed = if (docs.find(tab.expr)) |d| d.buf.isModified() else false;
    return if (changed) std.mem.concat(arena, u8, &.{ base, " *" }) else base;
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx.user) orelse return;
    if (ctx.tab.expr.len == 0) return message(ctx, "No file is open in this tab.");
    const doc = document(fr, ctx.tab) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return missing(ctx, err),
    };
    const st = try ctx.state(TabState);
    const main_size = s.top(.font_size);
    const size = if (st.font_size == 0) main_size else st.font_size;
    const bar_h = main_size * 2;
    const dim = ctx.rect.size();

    {
        _ = try s.push(.focus_active, .on);
        defer _ = s.pop(.focus_active);
        if (s.isFocusActive()) {
            fr.text_edit_mode = true;
            fr.text_edit_multiline = true;
            fr.last_text_panel = ctx.tab.panel.id;
        }
    }
    const key = try s.buildArena().print("text_{d}", .{ctx.tab.id});
    const r = try editor.build(s, &doc.buf, &st.ed, .{ .x = dim.x, .y = @max(0, dim.y - bar_h) }, .{ .font = fr.fonts.code, .font_size = size }, key);
    if (r.font_step != 0) st.font_size = std.math.clamp(size + @as(f32, @floatFromInt(r.font_step)), 6, 72);
    if (r.pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    try bottomBar(s, doc, fr.fonts.code, .{ .min = .{ .x = 0, .y = dim.y - bar_h }, .max = dim });
}

/// The bar below the text.
fn bottomBar(s: *core.State, doc: *const documents.Document, code_font: fnt.Tag, rect: Bounds) core.Error!void {
    const buf = &doc.buf;
    const cursor = buf.primarySelection().cursor;
    const p = buf.pointOf(cursor);
    _ = try s.setNextRect(rect);
    _ = try s.setNext(.flags, flag.draw_background);
    _ = try s.setNext(.child_layout_axis, .x);
    _ = try s.rowBegin();
    defer _ = s.rowEnd();
    _ = try s.push(.text_alignment, .center);
    defer _ = s.pop(.text_alignment);
    _ = try s.push(.pref_width, .textDim(10, 1));
    defer _ = s.pop(.pref_width);
    _ = try s.pushTag("weak");
    defer _ = s.popTag();
    _ = try s.push(.font, code_font);
    defer _ = s.pop(.font);
    _ = try ui.widgets.label(s, doc.path);
    _ = try s.spacer(s.em(1.5, 1));
    const line_start = buf.lineStart(p.row);
    _ = try ui.widgets.label(s, try s.buildArena().print("Line: {d}, Column: {d}, Offset: 0x{x}", .{ p.row + 1, 1 + cursor - line_start, cursor }));
    _ = try s.spacer(.pct(1, 0));
    _ = try ui.widgets.label(s, switch (buf.format.encoding) {
        .utf8 => "utf-8",
        .utf8_bom => "utf-8 bom",
        .utf16le => "utf-16 le",
        .utf16be => "utf-16 be",
    });
    _ = try ui.widgets.label(s, switch (buf.format.line_ending) {
        .lf => "lf",
        .crlf => "crlf",
    });
}

/// A file that cannot be read: why, in the middle of the view.
fn missing(ctx: Context, err: documents.OpenError) core.Error!void {
    const why = switch (err) {
        error.FileNotFound => "Could not find",
        error.FileTooBig => "Too large to open:",
        error.InvalidUtf16 => "Not valid UTF-16:",
        else => "Could not read",
    };
    try message(ctx, try ctx.ui.buildArena().print("{s} \"{s}\".", .{ why, ctx.tab.expr }));
}

/// `string` in the middle of the view.
fn message(ctx: Context, string: []const u8) core.Error!void {
    const s = ctx.ui;
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.columnBegin();
    defer _ = s.columnEnd();
    _ = try s.spacer(.pct(1, 0));
    _ = try s.setNext(.pref_height, s.em(3, 1));
    _ = try s.setNext(.text_alignment, .center);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNextTag("weak");
    _ = try ui.widgets.label(s, string);
    _ = try s.spacer(.pct(1, 0));
}
