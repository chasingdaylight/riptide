//! The text view: the file a tab names in an editor, with a bar below it
//! of the path, the cursor's line and column, and the indentation, the
//! encoding and the line endings; its tab is titled by the file's name,
//! marked while the text is not saved.
//!
//! After the `text` view (`RD_VIEW_UI_FUNCTION_DEF(text)`,
//! `src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; of its debugger parts, the
//! margins' breakpoints and stopped thread (#250), and the value hover
//! (#258).

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const code_colors = @import("code_colors.zig");
const debugger_margins = @import("debugger/margins.zig");
const value_hover = @import("debugger/hover/follow.zig");
const assist = @import("assist/follow.zig");
const semantic = @import("assist/semantic.zig");
const documents = @import("documents.zig");
const git_blame = @import("git_blame.zig");
const problems = @import("problems.zig");
const query_bar = @import("query_bar.zig");
const text_settings = @import("text_settings.zig");
const whitespace = @import("whitespace.zig");
const Offers = @import("debugger/Offers.zig");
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
    query: query_bar.Query = .{},
    /// The column selection the keyboard makes (`cursor_commands.zig`).
    column: ?text.cursors.ColumnMode = null,
};

/// The document of `tab`: its file, read when first shown; null while a
/// large file is read on a thread of its own.
pub fn document(fr: *Frame, tab: *const Tab) documents.OpenError!?*documents.Document {
    if (fr.documents.find(tab.expr)) |d| return d;
    const io = fr.io orelse return error.CannotRead;
    return fr.documents.request(io, tab.expr);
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
    const st = try ctx.state(TabState);
    const q = &st.query;
    // the tab's own font size, if it has one, which its panel pushed
    const main_size = s.top(.font_size);
    const dim = ctx.rect.size();
    const row_h = if (q.open) s.topPxHeight() else 0;

    var panel_focused = false;
    {
        _ = try s.push(.focus_active, .on);
        defer _ = s.pop(.focus_active);
        if (s.isFocusActive()) {
            panel_focused = true;
            fr.text_edit_mode = true;
            // Return accepts in the query, and types a new line in the text
            fr.text_edit_multiline = !q.open or q.contents_focused;
            fr.last_text_panel = ctx.tab.panel.id;
            fr.last_text_tab = ctx.tab.id;
            fr.undo_tree_design = false;
            // steps go by lines again (`prefer_disasm`)
            fr.debugger.prefer_disasm = false;
        }
    }
    var failed: ?documents.OpenError = null;
    const doc: ?*documents.Document = if (ctx.tab.expr.len == 0) null else document(fr, ctx.tab) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => blk: {
            failed = err;
            break :blk null;
        },
    };
    if (q.open) {
        const outcome = try query_bar.build(s, q, .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = dim.x, .y = row_h } }, fr.fonts.main, fr.fonts.code);
        try Offers.query(fr, s, ctx.tab.id, q);
        try answer(fr, ctx.tab, st, doc, outcome);
    }
    const d = doc orelse {
        if (failed) |err| return missing(ctx, err);
        if (ctx.tab.expr.len == 0) return message(ctx, "No file is open in this tab.");
        // frames go on while the file is read, to show it when it is
        s.is_animating = true;
        return message(ctx, try s.buildArena().print("Reading \"{s}\".", .{ctx.tab.expr}));
    };

    const indent = try whitespace.indent(fr, ctx.tab, d);
    const bar_h = main_size * 2;
    _ = try s.setNextRect(.{ .min = .{ .x = 0, .y = row_h }, .max = .{ .x = dim.x, .y = @max(row_h, dim.y - bar_h) } });
    const area = try s.buildBoxFromKey(0, .zero);
    {
        _ = try s.push(.parent, area);
        defer _ = s.pop(.parent);
        // the text has the keyboard unless the query does
        const text_focus: core.FocusKind = if (q.open and !q.contents_focused) .off else .none;
        _ = try s.push(.focus_hot, text_focus);
        defer _ = s.pop(.focus_hot);
        _ = try s.push(.focus_active, text_focus);
        defer _ = s.pop(.focus_active);
        const key = try s.buildArena().print("text_{d}", .{ctx.tab.id});
        try semantic.follow(fr, s.buildArena(), d);
        const debug_marks = try debugger_margins.marks(fr, s.buildArena(), d.path);
        const params: editor.Params = .{
            .font = fr.fonts.code,
            .font_size = main_size,
            .line_numbers = text_settings.lineNumbers(ctx.tab),
            .unusual = if (text_settings.markUnusual(ctx.tab)) fr.unusual_marking else null,
            .prose = code_colors.prose(d),
            .wrap = text_settings.lineWrapping(ctx.tab),
            .saved = if (d.saved) |*sv| sv else &d.opened,
            .opened = if (d.saved != null) &d.opened else null,
            .tab_width = try whitespace.tabWidth(fr),
            .indent = indent.unit(),
            .search = if (q.open and q.kind.isSearch()) q.text() else "",
            .highlighter = try semantic.highlighter(fr, s.buildArena(), d),
            .indenter = code_colors.indenter(d),
            .folder = code_colors.folder(d),
            .notes = try problems.notesOf(fr, s.buildArena(), d.path),
            .debug_marks = debug_marks,
            .annotations = if (git_blame.shown(ctx.tab)) try git_blame.notes(fr, d) else &.{},
        };
        const before = assist.before(&d.buf);
        const focused = panel_focused and text_focus != .off;
        const r = try editor.build(s, &d.buf, &st.ed, .{ .x = dim.x, .y = @max(0, dim.y - bar_h - row_h) }, params, key);
        try assist.follow(fr, s, ctx.tab.id, d, focused, r, before);
        try value_hover.follow(fr, s, &d.buf, d.path, r.hover);
        if (r.margin_click) |c| try debugger_margins.clicked(fr, s.buildArena(), d.path, c, debug_marks);
        if (r.font_step != 0) {
            const tab = ctx.tree.tabFromId(ctx.tab.id) orelse return;
            try ui.panels.View.setFontSize(ctx.tree, tab, main_size + @as(f32, @floatFromInt(r.font_step)));
        }
        // frames go on while a parse runs, to take its tree when it ends
        if (d.syntax) |*sy| if (sy.parsing()) {
            s.is_animating = true;
        };
        if (r.pressed) {
            q.contents_focused = true;
            try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
        }
    }
    try bottomBar(s, d, indent, fr.fonts.code, .{ .min = .{ .x = 0, .y = dim.y - bar_h }, .max = dim });
}

/// Does what the query's row asked.
fn answer(fr: *Frame, tab: *const Tab, st: *TabState, doc: ?*documents.Document, outcome: query_bar.Outcome) core.Error!void {
    const q = &st.query;
    switch (outcome) {
        .none, .changed => {},
        .canceled => q.close(),
        .accepted => switch (q.kind) {
            .search, .search_backwards => {
                q.keepNeedle();
                const d = doc orelse return;
                if (try editor.find.next(fr.documents.gpa, &d.buf, q.needle(), q.kind == .search_backwards)) st.ed.contain_cursor = true;
            },
            .replace => {
                q.keepWith();
                const d = doc orelse return;
                const found = editor.find.replaceNext(fr.documents.gpa, &d.buf, q.needle(), q.with()) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.RangeOutsideText, error.RangesOverlap => std.debug.panic("a replacement was out of order: {t}", .{err}),
                };
                if (found) st.ed.contain_cursor = true;
            },
            .goto_line => {
                const line = std.fmt.parseInt(u64, std.mem.trim(u8, q.text(), " \t"), 10) catch 0;
                if (line != 0) st.ed.goto_line = line;
                q.close();
            },
            .open, .open_project, .new_project, .new_minimal_project, .add_target, .add_breakpoint, .open_crash_dump, .open_crash_dump_in_engine, .write_crash_dump, .return_from_frame_with_value => {
                try fr.queue.push(@tagName(q.kind), .{ .tab = tab.id, .string = q.text() });
                q.close();
            },
            .rename => {
                try fr.queue.push("rename_symbol", .{ .tab = tab.id, .string = q.text() });
                q.close();
            },
            // a designer tab's, and the Files view's
            .save_as, .new_form, .filter, .rename_file, .new_file, .new_folder, .find_in_files, .replace_in_files, .find_include, .find_exclude, .goto_address, .find_in_memory => q.close(),
        },
    }
}

/// The bar below the text.
fn bottomBar(s: *core.State, doc: *const documents.Document, indent: text.whitespace.Indent, code_font: fnt.Tag, rect: Bounds) core.Error!void {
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
    _ = try ui.widgets.label(s, if (indent.tabs) "tabs" else try s.buildArena().print("{d} spaces", .{indent.width}));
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
pub fn message(ctx: Context, string: []const u8) core.Error!void {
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
