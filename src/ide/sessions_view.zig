//! The Sessions view (#896): what RIPTIDE keeps to reopen projects as they
//! were left (`docs/design.md`, "Reopening as it was left"), a row for each
//! file with its project, how long ago it was written and the texts not
//! saved in it, to open or to delete. Deleting one that has such texts, or
//! may have, asks first, over the window (`popup.zig`).

const std = @import("std");
const popup = @import("popup.zig");
const samePath = @import("../project/__root__.zig").CompileCommands.samePath;
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const view_tabs = @import("view_tabs.zig");
const Frame = @import("Frame.zig");
const Listing = @import("session/Listing.zig");

const Allocator = std.mem.Allocator;
const Context = ui.panels.View.Context;
const Entry = Listing.Entry;
const Io = std.Io;
const Spec = ui.commands.Spec;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;

pub const name = "sessions";

pub const Kind = enum { refresh_sessions, delete_session, show_session_file };

pub const specs = [_]Spec{
    .{ .name = "refresh_sessions", .display_name = "Refresh Sessions", .description = "Shows the Sessions view, what is kept read again.", .search_tags = "session,reopen,kept" },
    .{ .name = "delete_session", .display_name = "Delete Session", .description = "Deletes a session kept, chosen in the Sessions view; asks where it has texts not saved.", .search_tags = "session,reopen,kept,remove" },
    .{ .name = "show_session_file", .display_name = "Show Session File", .description = "Shows the file of a session kept, chosen in the Sessions view, in the Explorer.", .search_tags = "session,reopen,kept,reveal" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
};

/// Runs `kind` for the session's file `file`.
pub fn run(fr: *Frame, kind: Kind, file: []const u8, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const folder = fr.session.folder orelse return fr.setStatus(nowhere);
    const list = &fr.sessions;
    if (kind == .refresh_sessions) {
        list.stale = true;
        _ = try view_tabs.show(fr, name);
        return;
    }
    if (file.len == 0) {
        _ = try view_tabs.show(fr, name);
        return fr.setStatus("Choose a session in the Sessions view");
    }
    const path = try Io.Dir.path.join(arena, &.{ folder, file });
    if (kind == .show_session_file) {
        const shell = fr.shell orelse return fr.setStatus("The shell cannot be reached here");
        shell.reveal(arena, path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidUtf8, error.Failed => fr.setStatus("Windows could not show the file"),
        };
        return;
    }
    if (isOwn(fr, path)) return fr.setStatus("This window has that session, and writes it as you work");
    list.stale = true;
    // as it is now, which the list may not show
    const e = try Listing.entryOf(arena, io, folder, file) orelse return fr.setStatus("That session is gone, or cannot be read");
    if (!e.precious()) return delete(fr, io, folder, &e);
    // a key meant for something else does not answer
    fr.popup_keys.reset();
    try list.ask(&e);
}

const nowhere = "Sessions are kept only for a settings file in your profile folder";

fn isOwn(fr: *const Frame, path: []const u8) bool {
    return if (fr.session.store) |s| samePath(s.path, path) else false;
}

fn delete(fr: *Frame, io: Io, folder: []const u8, e: *const Entry) Allocator.Error!void {
    fr.sessions.stale = true;
    fr.setStatus(if (Listing.delete(fr.session.gpa, io, folder, e.name, e.hash)) |_| "The session is deleted" else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InUse => "Not deleted: another window has that session",
        error.Changed => "Not deleted: the session was written again meanwhile",
        error.CannotDelete => "The session could not be deleted",
    });
}

/// Asks about the one `run` left over `window` (from `popup.build`).
pub fn buildQuestion(fr: *Frame, s: *core.State, window: core.Bounds) core.Error!void {
    const e = if (fr.sessions.asked) |*e| e else return;
    const labels: popup.Labels = .{ .yes = "Delete", .no = "Cancel" };
    const answer = try popup.askWith(fr, s, "Delete this session?", try detail(s.buildArena(), e), labels, window) orelse return;
    defer fr.sessions.asked = null;
    if (answer != .yes) return;
    try delete(fr, fr.io orelse return, fr.session.folder orelse return, e);
}

/// The most files named in the question.
const most_named = 8;

/// What the question about `e` says.
fn detail(arena: Allocator, e: *const Entry) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(arena, "{s}\n", .{projectOf(e)});
    if (e.texts.len != 0) try out.print(arena, "{s} not saved, gone for good with it:\n", .{try counted(arena, e.texts.len)});
    for (e.texts[0..@min(e.texts.len, most_named)]) |t| try out.print(arena, "{s}\n", .{t});
    if (e.texts.len > most_named) try out.print(arena, "and {d} more\n", .{e.texts.len - most_named});
    if (e.damaged) try out.appendSlice(arena, "A part of it cannot be read, and may be a text not saved.\n");
    return std.mem.trimEnd(u8, out.items, "\n");
}

fn counted(arena: Allocator, n: usize) Allocator.Error![]const u8 {
    return if (n == 1) "1 text" else arena.print("{d} texts", .{n});
}

fn projectOf(e: *const Entry) []const u8 {
    const root = e.root orelse return e.name;
    return if (root.len == 0) "The window without a project" else root;
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const folder = fr.session.folder orelse return text_view.message(ctx, nowhere ++ ".");
    const io = fr.io orelse return;
    const list = &fr.sessions;
    if (list.stale) try list.read(io, folder);
    const st = try ctx.state(TabState);

    _ = try s.setNext(.focus_hot, .on);
    _ = try s.setNext(.focus_active, .on);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const nav = try s.buildBoxFromString(flag.default_focus_nav_y, "###sessions");
    _ = try s.push(.parent, nav);
    defer _ = s.pop(.parent);

    const params: widgets.ScrollListParams = .{
        .dim_px = ctx.rect.size(),
        .row_height_px = @floor(s.top(.font_size) * 2.4),
        .cursor_range = .{ .{}, .{} },
        .item_range = .{ .max = @intCast(list.entries.len + 1) },
    };
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    const now = Io.Clock.real.now(io);
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const out = if (i == 0) try head(fr, s) else try row(fr, s, folder, &list.entries[@intCast(i - 1)], now);
        pressed = pressed or out;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
}

/// The row over the others; whether its button was pressed.
fn head(fr: *Frame, s: *core.State) core.Error!bool {
    try begin(s);
    defer end(s);
    const pressed = try button(fr, s, "Refresh", "refresh_sessions", "");
    _ = try s.setNext(.pref_width, .pct(1, 0));
    const n = fr.sessions.entries.len;
    _ = try widgets.label(s, if (n == 0) "Nothing is kept" else try s.buildArena().print("{d} kept, as you left them; they stay until you delete them", .{n}));
    return pressed;
}

fn row(fr: *Frame, s: *core.State, folder: []const u8, e: *const Entry, now: Io.Timestamp) core.Error!bool {
    const arena = s.buildArena();
    const own = isOwn(fr, try Io.Dir.path.join(arena, &.{ folder, e.name }));
    try begin(s);
    defer end(s);
    // the buttons first, so that a narrow panel cuts the words off rather than them
    var pressed = false;
    if (own) _ = try s.spacer(s.em(8, 1)) else pressed = try button(fr, s, "Delete", "delete_session", e.name);
    const root = e.root orelse "";
    if (own) {
        _ = try s.spacer(s.em(8, 1));
    } else if (!e.aside and !e.gone and root.len != 0) {
        pressed = try button(fr, s, "Open", "open_project", root) or pressed;
    } else pressed = try button(fr, s, "Show File", "show_session_file", e.name) or pressed;
    _ = try widgets.label(s, projectOf(e));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, if (own) "this window's" else try ago(arena, now.nanoseconds - e.written.nanoseconds));
    if (e.aside) {
        _ = try s.setNextTag("weak");
        _ = try widgets.label(s, "kept aside, as not all of it could be reopened");
    }
    if (e.gone) {
        _ = try s.setNextTag("weak");
        _ = try widgets.label(s, "its folder is gone");
    }
    _ = try s.setNext(.pref_width, .pct(1, 0));
    if (e.damaged) {
        _ = try s.setNextTag("bad");
        _ = try widgets.label(s, if (e.texts.len == 0) "a part cannot be read, and may be a text not saved" else try arena.print("{s}, and a part that cannot be read", .{try textsOf(arena, e)}));
    } else if (e.texts.len != 0) {
        _ = try s.setNextTag("neutral");
        _ = try widgets.label(s, try textsOf(arena, e));
    } else {
        _ = try s.setNextTag("weak");
        _ = try widgets.label(s, "all saved");
    }
    return pressed;
}

fn textsOf(arena: Allocator, e: *const Entry) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(arena, "{s} not saved: ", .{try counted(arena, e.texts.len)});
    for (e.texts[0..@min(e.texts.len, most_named)], 0..) |t, i| try out.print(arena, "{s}{s}", .{ if (i == 0) "" else ", ", Io.Dir.path.basename(t) });
    if (e.texts.len > most_named) try out.print(arena, " and {d} more", .{e.texts.len - most_named});
    return out.items;
}

/// `ns` as how long ago that was.
pub fn ago(arena: Allocator, ns: i96) Allocator.Error![]const u8 {
    const minutes = @divFloor(ns, std.time.ns_per_min);
    if (minutes < 1) return "just now";
    const units = [_]struct { i96, []const u8 }{ .{ 365 * 24 * 60, "year" }, .{ 30 * 24 * 60, "month" }, .{ 24 * 60, "day" }, .{ 60, "hour" }, .{ 1, "minute" } };
    for (units) |u| {
        const n = @divFloor(minutes, u[0]);
        if (n > 0) return arena.print("{d} {s}{s} ago", .{ n, u[1], if (n == 1) "" else "s" });
    }
    return "just now";
}

fn begin(s: *core.State) core.Error!void {
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    _ = try s.spacer(s.em(0.5, 1));
    _ = try s.push(.pref_width, .textDim(1, 1));
}

fn end(s: *core.State) void {
    _ = s.pop(.pref_width);
    _ = s.rowEnd();
}

/// A button that queues `command` with `string`; whether it was pressed.
fn button(fr: *Frame, s: *core.State, label: []const u8, command: []const u8, string: []const u8) core.Error!bool {
    _ = try s.setNext(.pref_width, s.em(8, 1));
    const sig = try widgets.button(s, try s.buildArena().print("{s}###{s}_{s}", .{ label, command, string }));
    if (sig.clicked()) try fr.queue.push(command, .{ .string = string });
    return sig.pressed();
}
