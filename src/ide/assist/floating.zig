//! The completion list, the code actions' list (`actions.zig`), the call
//! helper and the hover box, built first in
//! the frame as the RAD Debugger builds its floating views, so that they
//! are drawn over the panels and take their keys before the editor; at the
//! places the text view gave in the last build.

const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../ui/__root__.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");
const actions = @import("actions.zig");
const follow = @import("follow.zig");

const Allocator = std.mem.Allocator;
const Bounds = core.Bounds;
const State = core.State;
const core = ui.core;
const editor = ui.editor;
const features = rstd.lsp.features;
const fuzzy = rstd.rgl.drawlist.fuzzy;
const positions = @import("../../lsp/__root__.zig").positions;
const text = rstd.text;

/// The document of the tab the views are about, while it is open.
fn documentOf(fr: *Frame) ?*Document {
    const tab = fr.tree.tabFromId(fr.assist.tab) orelse return null;
    return fr.documents.find(tab.expr);
}

/// Builds what is open within `window`.
pub fn build(fr: *Frame, s: *State, window: Bounds) core.Error!void {
    const as = &fr.assist;
    as.clock = @as(f64, @floatFromInt(s.input.now_us)) / std.time.us_per_s;
    // the text view did not follow its tab in the last build: it is gone
    if (!as.built and as.tab != 0) {
        try as.closeAll(fr);
        as.tab = 0;
    }
    as.built = false;
    if (fr.lister.open) return as.closeAll(fr);
    const doc = documentOf(fr) orelse return;
    const anchor = as.cursor_anchor orelse return;
    const arena = s.buildArena();
    const buf = &doc.buf;
    const cursor = buf.primarySelection().cursor;

    var at = anchor;
    if (as.call.shown) |call| at.y += try editor.call_helper.build(s, call, anchor, fr.fonts.code);

    const c = &as.completion;
    if (try actions.build(fr, s, doc, at, window)) {
        // the code actions' list in place of the completion's
    } else if (c.open and c.start <= cursor) {
        const needle = try buf.slice(arena, .{ .min = c.start, .max = cursor });
        var rows: std.ArrayList(editor.completion_list.Row) = .empty;
        var which: std.ArrayList(usize) = .empty;
        for (c.items, 0..) |item, i| {
            if (needle.len != 0 and (try fuzzy.find(arena, needle, item.filter_text)).ranges.len == 0) continue;
            try rows.append(arena, .{
                .label = item.label,
                .detail = item.detail,
                .documentation = if (item.documentation) |d| d.value else "",
            });
            try which.append(arena, i);
        }
        var outcome = editor.completion_list.keys(s, &c.list, rows.items.len);
        if (outcome == .none) outcome = try editor.completion_list.build(s, &c.list, rows.items, needle, at, window, .{ .code = fr.fonts.code, .main = fr.fonts.main });
        switch (outcome) {
            .none => if (rows.items.len == 0 and !c.incomplete) try as.closeCompletion(fr),
            .canceled => {
                as.dismissed = c.start;
                try as.closeCompletion(fr);
            },
            .chosen => |i| {
                try choose(arena, buf, c.items[which.items[i]], c.start);
                try as.closeCompletion(fr);
                // the call it may begin
                if (as.call.shown != null) try follow.askCall(fr, arena, doc);
            },
        }
    } else if (as.call.shown != null and s.slotPress(.cancel)) try as.closeCall(fr);

    // the debugger's value hover in its place while it shows
    if (as.hoverShown() and !fr.debugger.tables.hover.shown) {
        as.hover.over = try editor.hover_box.build(s, .{ .notes = as.hover.notes, .text = as.hover.text }, as.hover.anchor, window, fr.fonts.code);
    } else as.hover.over = false;
}

/// Puts `item` in, over the word from `start` to the cursor where it has no
/// edit of its own, with its additional edits, as one step; the cursor
/// after what it put in.
fn choose(arena: Allocator, buf: *text.Buffer, item: features.CompletionItem, start: u64) Allocator.Error!void {
    const cursor = buf.primarySelection().cursor;
    const Rep = text.Replacement;
    var reps: std.ArrayList(Rep) = .empty;
    const main: Rep = if (item.edit) |e| .{
        .range = try rangeOf(arena, buf, e.range),
        .text = try plain(arena, item, e.new_text),
    } else .{ .range = .{ .min = start, .max = cursor }, .text = try plain(arena, item, item.insert_text) };
    // the edit is to end at the cursor at least, as servers mean it to
    var main_range = main.range;
    main_range.max = @max(main_range.max, @min(cursor, buf.len()));
    try reps.append(arena, .{ .range = main_range, .text = main.text });
    for (item.additional_edits) |e| {
        const r = try rangeOf(arena, buf, e.range);
        if (r.max > main_range.min and r.min < main_range.max) continue;
        try reps.append(arena, .{ .range = r, .text = e.new_text });
    }
    std.mem.sort(Rep, reps.items, {}, struct {
        fn lt(_: void, x: Rep, y: Rep) bool {
            return x.range.min < y.range.min;
        }
    }.lt);
    // where the main text ends once every edit before it is made
    var end = main_range.min + main.text.len;
    for (reps.items) |r| if (r.range.min < main_range.min) {
        end = end + r.text.len - r.range.len();
    };
    buf.edit(reps.items, &.{text.Selection.at(end)}, 0, .other) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // a server's edits that overlap or fall outside the text are left out
        error.RangeOutsideText, error.RangesOverlap => {},
    };
}

fn plain(arena: Allocator, item: features.CompletionItem, s: []const u8) Allocator.Error![]const u8 {
    return if (item.snippet) features.plainFromSnippet(arena, s) else s;
}

fn rangeOf(arena: Allocator, buf: *const text.Buffer, r: rstd.lsp.types.Range) Allocator.Error!text.Range {
    const a = try positions.offsetAt(arena, buf, r.start);
    const b = try positions.offsetAt(arena, buf, r.end);
    return .{ .min = @min(a, b), .max = @max(a, b) };
}
