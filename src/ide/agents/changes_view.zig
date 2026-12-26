//! The Agent Changes view (#458): the project's files changed on disk
//! since the first agent's tab started (`Changes.zig`), each a row with
//! its path and Put Back, then its diff in the Git Diff tab's rows, each
//! hunk's heading with Put Back of its own; putting back is asked about
//! first, over the window, as discarding is in the Git view. A click on a
//! line, or Return on the selected one, opens the file at it. Start Over
//! takes the files as they are now.

const std = @import("std");
const git_diff_view = @import("../git_diff_view.zig");
const popup = @import("../popup.zig");
const text_view = @import("../text_view.zig");
const ui = @import("../../ui/__root__.zig");
const Saver = @import("../../saving/Saver.zig");
const Changes = @import("Changes.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;

pub const name = "agent_changes";

const detail = "The file is written as it was when the agent's tab started; an open tab reads it again.";

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
};

const Row = union(enum) {
    top,
    file: usize,
    line: struct { file: usize, line: usize, hunk: usize },
};

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const io = fr.io orelse return;
    if (fr.projects.current == null) return text_view.message(ctx, "No project is open.");
    const arena = s.buildArena();
    // the files change under it
    fr.redrawIn(1_000_000);
    const fs = try fr.agent_changes.scan(io, Io.Clock.awake.now(io).toMicroseconds());

    var rows: std.ArrayList(Row) = .empty;
    try rows.append(arena, .top);
    for (fs, 0..) |f, i| {
        try rows.append(arena, .{ .file = i });
        var hunk: usize = 0;
        for (f.lines, 0..) |l, j| {
            if (l.kind == .hunk) hunk += 1;
            try rows.append(arena, .{ .line = .{ .file = i, .line = j, .hunk = hunk -| 1 } });
        }
    }

    const st = try ctx.state(TabState);
    const n: i64 = @intCast(rows.items.len);
    const params: widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = @floor(s.top(.font_size) * 1.8),
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const sig = try row(fr, s, io, fs, rows.items[index], index, i + 1 == st.cursor[1], ctx.tab.id);
        pressed = pressed or sig.pressed;
        if (sig.clicked) chosen = index;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const c = chosen orelse return;
    const r = switch (rows.items[c]) {
        .line => |r| r,
        else => return,
    };
    const f = fs[r.file];
    const l = f.lines[r.line];
    if (l.at == 0 or f.kind == .deleted) return;
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}", .{ f.path, l.at }) });
}

const Outcome = struct { pressed: bool = false, clicked: bool = false };

fn row(fr: *Frame, s: *core.State, io: Io, fs: []const Changes.File, r: Row, i: usize, selected: bool, tab: ui.panels.Panel.Id) core.Error!Outcome {
    const arena = s.buildArena();
    switch (r) {
        .top => {
            _ = try s.setNext(.child_layout_axis, .x);
            const box = try s.buildBoxFromPrint(0, "##agent_changes_top_{d}", .{tab});
            _ = try s.push(.parent, box);
            defer _ = s.pop(.parent);
            const ch = &fr.agent_changes;
            const what = if (!ch.started)
                "Changes are followed from the start of an agent's tab."
            else if (fs.len == 0)
                "No file changed since the agent's tab started."
            else
                try arena.print("{d} file{s} changed since the agent's tab started.", .{ fs.len, if (fs.len == 1) "" else "s" });
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try s.setNextTag("weak");
            _ = try widgets.label(s, what);
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            const sig = try widgets.button(s, "Start Over###agent_changes_start_over");
            if (sig.clicked()) {
                const p = if (fr.projects.current) |*p| p else return .{};
                try ch.begin(io, p.root);
            }
            return .{ .pressed = sig.pressed() };
        },
        .file => |k| {
            const f = fs[k];
            if (selected) _ = try s.setNextTag("pop");
            _ = try s.setNext(.child_layout_axis, .x);
            const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | (if (selected) flag.draw_background else 0), "##agent_changes_file_{d}_{d}", .{ tab, i });
            _ = try s.push(.parent, box);
            defer _ = s.pop(.parent);
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try widgets.label(s, try arena.print("{s} ({t})", .{ f.name, f.kind }));
            const pressed = try putBack(fr, s, f.path, null);
            const sig = s.signalFromBox(box);
            return .{ .pressed = pressed or sig.pressed(), .clicked = sig.clicked() };
        },
        .line => |at| {
            const f = fs[at.file];
            const l = f.lines[at.line];
            const box = try git_diff_view.beginLine(s, fr, l, tab, i, selected);
            var pressed = false;
            if (l.kind == .hunk and f.kind == .changed) {
                _ = try s.spacer(.pct(1, 0));
                pressed = try putBack(fr, s, f.path, at.hunk);
            }
            const sig = git_diff_view.endLine(s, box);
            return .{ .pressed = pressed or sig.pressed(), .clicked = sig.clicked() };
        },
    }
}

/// Put Back of a file or of its hunk `hunk`; whether it was pressed.
fn putBack(fr: *Frame, s: *core.State, path: []const u8, hunk: ?usize) core.Error!bool {
    _ = try s.setNext(.pref_width, .textDim(1, 1));
    const key = if (hunk) |h| try s.buildArena().print("Put Back###agent_put_back_{s}_{d}", .{ path, h }) else try s.buildArena().print("Put Back###agent_put_back_{s}", .{path});
    const sig = try widgets.button(s, key);
    if (sig.clicked()) try fr.agent_changes.ask(path, hunk);
    return sig.pressed();
}

/// The question of putting back, if one is asked, over `window`; Yes
/// writes the file.
pub fn buildQuestion(fr: *Frame, s: *core.State, window: core.Bounds) core.Error!void {
    const q = fr.agent_changes.asking orelse return;
    const arena = s.buildArena();
    const base = Io.Dir.path.basename(q.path);
    const title = if (q.hunk != null) try arena.print("Put back the hunk of {s}?", .{base}) else try arena.print("Put back {s}?", .{base});
    const answer = try popup.ask(fr, s, title, detail, window) orelse return;
    if (answer == .yes) try write(fr, arena, q);
    fr.agent_changes.answered();
}

fn write(fr: *Frame, arena: Allocator, q: Changes.PutBack) Allocator.Error!void {
    const io = fr.io orelse return;
    const f = for (fr.agent_changes.files) |f| {
        if (std.mem.eql(u8, f.path, q.path)) break f;
    } else return;
    if (try Changes.putBackText(arena, f, q.hunk)) |text| {
        fr.documents.saver.save(arena, io, f.path, text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => |e| fr.setStatus(try arena.print("Not put back: {s}", .{Saver.why(e)})),
        };
    } else Io.Dir.cwd().deleteFile(io, f.path) catch fr.setStatus("The file could not be put back.");
    fr.agent_changes.stale();
    fr.documents.stale = true;
    fr.projects.markStale();
}
