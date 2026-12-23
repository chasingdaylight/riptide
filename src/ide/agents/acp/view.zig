//! The Agent view (#467; "The Agent Client Protocol, as the other path"
//! in the design): an agent's session in rows (`rows.zig`), as the Git
//! view's, the newest at the bottom and followed while the view is at the
//! bottom: its heading with Cancel, Restart and Show Log; the transcript,
//! each tool call with its diff in the Git Diff tab's rows and its
//! permission request as buttons, Accept and Reject on a diff's first row
//! (#456); the plan; and the prompt, a line edit that Return sends. What a
//! button does is done after the rows are built, as it may free what they
//! show.

const std = @import("std");
const rstd = @import("rstd");
const git_diff_view = @import("../../git_diff_view.zig");
const text_view = @import("../../text_view.zig");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const Agents = @import("Agents.zig");
const Connection = @import("Connection.zig");
const Diffs = @import("Diffs.zig");
const files = @import("files.zig");
const rows_mod = @import("rows.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;
const Row = rows_mod.Row;
const types = rstd.acp.types;
const fnt = rstd.rgl.font.cache;

pub const name = Agents.view_name;

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
    edit_buf: [4096]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    prompt_buf: [4096]u8 = undefined,
    prompt_len: usize = 0,
    /// The rows at the last build, and whether the view was at their end.
    seen_rows: i64 = 0,
    at_end: bool = true,
    show_log: bool = false,
    /// The thoughts unfolded, by their message's index.
    unfolded: [64]usize = undefined,
    unfolded_len: usize = 0,
    /// Whether the view had the focus at the last build, and whether the
    /// prompt is to start editing once it is shown, as focus arrived.
    was_focused: bool = false,
    begin_edit: bool = false,
};

/// What a row's button asks, done after the rows are built.
const Action = union(enum) {
    start: []const u8,
    login: usize,
    retry,
    cancel,
    restart,
    toggle_log,
    choose: struct { tool: []const u8, option: []const u8 },
    unfold: usize,
    prompt,
    open: struct { path: []const u8, line: u32 },
};

/// The agent's name, and a mark while it asks.
pub fn title(arena: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8 {
    const base = if (tab.expr.len != 0) tab.expr else "Agent";
    const p = user orelse return base;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const c = fr.acp.connection(tab.id) orelse return base;
    if (c.session.asked.items.len != 0) return arena.print("{s}: asks", .{base});
    return base;
}

const WrapCtx = struct { s: *core.State, main: ?fnt.Tag, code: ?fnt.Tag, max: f32 };

fn wrapLine(ctx: ?*anyopaque, arena: Allocator, line: []const u8, code: bool) Allocator.Error![]const []const u8 {
    const w: *const WrapCtx = @ptrCast(@alignCast(ctx orelse return arena.dupe([]const u8, &.{line})));
    if (line.len == 0) return arena.dupe([]const u8, &.{""});
    const cache = w.s.font_cache orelse return arena.dupe([]const u8, &.{line});
    const f = (if (code) w.code else w.main) orelse return arena.dupe([]const u8, &.{line});
    return cache.wrappedLines(arena, f, w.s.top(.font_size), 0, w.s.top(.tab_size), line, w.max) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => arena.dupe([]const u8, &.{line}),
    };
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const arena = s.buildArena();
    const st = try ctx.state(TabState);
    st.edit.buffer = &st.edit_buf;
    const t = fr.acp.of(ctx.tab.id);
    const conn = if (t) |x| x.conn else null;

    var names: std.ArrayList([]const u8) = .empty;
    if (fr.acp.profiles.find(ctx.tab.expr) != null) {
        try names.append(arena, ctx.tab.expr);
    } else for (try fr.acp.profiles.all(arena)) |pr| try names.append(arena, pr.name);
    if (conn == null and names.items.len == 0) return text_view.message(ctx, "No agent of the Agent Client Protocol is known: name one in the user file (agent_client).");

    const fs = s.top(.font_size);
    const row_h = @floor(fs * 1.8);
    var wrap_ctx: WrapCtx = .{ .s = s, .main = fr.fonts.main, .code = fr.fonts.code, .max = @max(fs * 10, ctx.rect.size().x - fs * 4) };
    var spare: Diffs = .init(arena);
    const diffs = if (t) |x| &x.diffs else &spare;
    const rows = try rows_mod.build(arena, conn, diffs, .{ .ctx = &wrap_ctx, .func = wrapLine }, .{
        .agents = names.items,
        .failed = if (t) |x| x.failed else "",
        .show_log = st.show_log,
        .unfolded = st.unfolded[0..st.unfolded_len],
    });

    const n: i64 = @intCast(rows.len);
    const visible = std.math.lossyCast(i64, ctx.rect.size().y / row_h);
    // the newest rows followed while the view is at the end
    if (n != st.seen_rows and st.at_end) {
        st.scroll_pt.targetIdx(@max(0, n - visible));
        st.cursor[1] = n;
    }
    st.seen_rows = n;
    const params: widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    if (st.cursor[1] > n) st.cursor[1] = n;
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    if (focused) fr.acp.last_tab = ctx.tab.id;
    // focus arriving starts the prompt, unless a request waits for Return
    if (focused and !st.was_focused) st.begin_edit = if (conn) |c| c.session.asked.items.len == 0 else true;
    if (!focused) st.begin_edit = false;
    st.was_focused = focused;
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var action: ?Action = null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const out = try row(fr, s, conn, st, rows[index], index, i + 1 == st.cursor[1], ctx.tab.id);
        pressed = pressed or out.pressed;
        if (out.editing) fr.text_edit_mode = true;
        if (out.action) |a| action = action orelse a;
    }
    sl.end(s);
    st.at_end = st.scroll_pt.idx + visible >= n;
    // Return on a request's row takes its first allow
    if (focused and action == null and st.cursor[1] >= 1 and s.slotPress(.accept)) {
        if (conn) |c| action = try acceptOn(arena, c, rows[@intCast(st.cursor[1] - 1)]);
    }
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    if (action) |a| try act(fr, st, ctx.tab, conn, a, arena);
}

fn acceptOn(arena: Allocator, c: *Connection, r: Row) Allocator.Error!?Action {
    const tool = switch (r) {
        .options => |x| x,
        .diff_top => |d| d.tool,
        else => return null,
    };
    const id = c.session.tools.items[tool].id;
    const asked = c.session.askedAbout(id) orelse return null;
    const o = rows_mod.firstOf(asked.options, &.{.allow_once}) orelse return null;
    return .{ .choose = .{ .tool = try arena.dupe(u8, id), .option = try arena.dupe(u8, o.id) } };
}

fn act(fr: *Frame, st: *TabState, tab: *const Tab, conn: ?*Connection, a: Action, arena: Allocator) Allocator.Error!void {
    switch (a) {
        .start => |n| try fr.acp.start(fr, tab.id, n),
        .restart => try fr.acp.start(fr, tab.id, tab.expr),
        .toggle_log => st.show_log = !st.show_log,
        .unfold => |m| if (st.unfolded_len < st.unfolded.len) {
            st.unfolded[st.unfolded_len] = m;
            st.unfolded_len += 1;
        },
        .open => |o| try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}", .{ o.path, o.line }) }),
        .login, .retry, .cancel, .choose, .prompt => {
            const c = conn orelse return;
            switch (a) {
                .login => |m| if (m < c.agent.auth_methods.len) try c.login(c.agent.auth_methods[m].id),
                .retry => try c.retry(),
                .cancel => try c.cancel(),
                .choose => |ch| try c.choose(ch.tool, ch.option),
                .prompt => {
                    // the prompt stays the place typed into
                    st.begin_edit = true;
                    const text = std.mem.trim(u8, st.prompt_buf[0..st.prompt_len], " \t");
                    if (text.len == 0) return;
                    if (try c.prompt(text)) {
                        st.prompt_len = 0;
                        st.at_end = true;
                    } else fr.setStatus("The agent is busy: wait for its answer, or cancel the turn.");
                },
                else => {},
            }
        },
    }
}

const Outcome = struct { pressed: bool = false, editing: bool = false, action: ?Action = null };

fn row(fr: *Frame, s: *core.State, conn: ?*Connection, st: *TabState, r: Row, i: usize, selected: bool, tab: u64) core.Error!Outcome {
    const arena = s.buildArena();
    if (r == .diff_line) {
        const d = r.diff_line;
        const c = conn orelse return .{};
        const t = &c.session.tools.items[d.tool];
        const df = rows_mod.diffOf(&c.session, d.tool, d.content) orelse return .{};
        const tt = fr.acp.of(tab) orelse return .{};
        const lines = try tt.diffs.get(t.id, d.content, df);
        if (d.line >= lines.len) return .{};
        const l = lines[d.line];
        const box = try git_diff_view.beginLine(s, fr, l, tab, i, selected);
        const sig = git_diff_view.endLine(s, box);
        const open: ?Action = if (sig.clicked() and l.at != 0) .{ .open = .{ .path = try arena.dupe(u8, df.path), .line = l.at } } else null;
        return .{ .pressed = sig.pressed(), .action = open };
    }
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const clickable = switch (r) {
        .location => true,
        .text => |x| x.fold,
        else => false,
    };
    const box = try s.buildBoxFromPrint((if (clickable) flag.clickable | flag.draw_hot_effects else 0) | (if (selected) flag.draw_background else 0), "##agent_row_{d}_{d}", .{ tab, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.spacer(s.em(0.5, 1));
    var out: Outcome = .{};
    switch (r) {
        .heading => out = try heading(s, conn, st, tab),
        .notice => |text| {
            _ = try s.setNextTag("bad");
            try fill(s, text);
        },
        .log => |line| {
            _ = try s.setNext(.font, fr.fonts.code);
            _ = try s.setNextTag("weak");
            try fill(s, line);
        },
        .login => |m| if (conn) |c| {
            const method = c.agent.auth_methods[m];
            if (method.kind == .terminal) {
                const cmd = try std.mem.join(arena, " ", method.args);
                try fill(s, try arena.print("{s}: run the agent with {s} in a terminal, then try again.", .{ method.name, cmd }));
                if (try button(s, "Try Again", "agent_retry", tab, m)) out.action = .retry;
            } else {
                try fill(s, if (method.description.len != 0) try arena.print("{s}: {s}", .{ method.name, method.description }) else method.name);
                if (try button(s, "Log In", "agent_login", tab, m)) out.action = .{ .login = m };
            }
        },
        .start => |n| {
            try fill(s, try arena.print("{s} is not running.", .{n}));
            if (try button(s, try arena.print("Start {s}", .{n}), "agent_start", tab, i)) out.action = .{ .start = n };
        },
        .gap, .diff_line => {},
        .text => |x| {
            if (x.code) _ = try s.setNext(.font, fr.fonts.code);
            if (x.role != .agent) _ = try s.setNextTag("weak");
            const shown = if (x.role == .user) try arena.print("> {s}", .{x.line}) else if (x.fold) try arena.print("{s} ...", .{x.line}) else x.line;
            try fill(s, shown);
            if (x.fold and s.signalFromBox(box).clicked()) out.action = .{ .unfold = x.message };
        },
        .tool => |k| if (conn) |c| {
            const t = &c.session.tools.items[k];
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            _ = try s.setNextTag("weak");
            _ = try widgets.label(s, try arena.print("[{t}]", .{t.kind}));
            try fill(s, if (t.title.len != 0) t.title else t.id);
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            const state: []const u8 = if (t.canceled) "canceled" else switch (t.status) {
                .pending => "pending",
                .in_progress => "running",
                .completed => "done",
                .failed => "failed",
            };
            _ = try s.setNextTag(if (t.status == .completed and !t.canceled) "good" else if (t.status == .failed or t.canceled) "bad" else "weak");
            _ = try widgets.label(s, state);
        },
        .tool_text => |x| {
            _ = try s.spacer(s.em(1, 1));
            _ = try s.setNext(.font, fr.fonts.code);
            _ = try s.setNextTag("weak");
            try fill(s, x.line);
        },
        .location => |x| if (conn) |c| {
            const l = c.session.tools.items[x.tool].locations[x.index];
            _ = try s.spacer(s.em(1, 1));
            const shown = shortPath(fr, l.path);
            try fill(s, if (l.line) |n| try arena.print("{s}:{d}", .{ shown, n }) else shown);
            if (s.signalFromBox(box).clicked()) out.action = .{ .open = .{ .path = try arena.dupe(u8, l.path), .line = l.line orelse 1 } };
        },
        .diff_top => |d| if (conn) |c| {
            const df = rows_mod.diffOf(&c.session, d.tool, d.content) orelse return .{};
            const what = if (df.old_text == null) "A new file" else "A change of";
            try fill(s, try arena.print("{s} {s}", .{ what, shortPath(fr, df.path) }));
            const t = &c.session.tools.items[d.tool];
            if (c.session.askedAbout(t.id)) |asked| {
                const yes = rows_mod.firstOf(asked.options, &.{ .allow_once, .allow_always });
                const no = rows_mod.firstOf(asked.options, &.{ .reject_once, .reject_always });
                if (yes) |o| if (try button(s, "Accept", "agent_accept", tab, i)) {
                    out.action = .{ .choose = .{ .tool = try arena.dupe(u8, t.id), .option = try arena.dupe(u8, o.id) } };
                };
                if (no) |o| if (try button(s, "Reject", "agent_reject", tab, i)) {
                    out.action = .{ .choose = .{ .tool = try arena.dupe(u8, t.id), .option = try arena.dupe(u8, o.id) } };
                };
            }
        },
        .options => |k| if (conn) |c| {
            const t = &c.session.tools.items[k];
            const asked = c.session.askedAbout(t.id) orelse return .{};
            // with a diff, its Accept and Reject stand for the first of each
            var has_diff = false;
            for (t.content) |x| has_diff = has_diff or x == .diff;
            try fill(s, if (has_diff) "The agent asks to make the change above." else "The agent asks:");
            const yes = if (has_diff) rows_mod.firstOf(asked.options, &.{ .allow_once, .allow_always }) else null;
            const no = if (has_diff) rows_mod.firstOf(asked.options, &.{ .reject_once, .reject_always }) else null;
            for (asked.options, 0..) |o, n| {
                if (same(yes, o) or same(no, o)) continue;
                if (try button(s, o.name, "agent_option", tab, i * 64 + n)) out.action = .{ .choose = .{ .tool = try arena.dupe(u8, t.id), .option = try arena.dupe(u8, o.id) } };
            }
        },
        .plan_heading => {
            _ = try s.setNextTag("weak");
            try fill(s, "Plan");
        },
        .plan => |k| if (conn) |c| {
            const e = c.session.plan[k];
            const mark: []const u8 = switch (e.status) {
                .pending => "[ ]",
                .in_progress => "[>]",
                .completed => "[x]",
            };
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            _ = try widgets.label(s, mark);
            if (e.status == .completed) _ = try s.setNextTag("weak");
            try fill(s, e.content);
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            _ = try s.setNextTag("weak");
            _ = try widgets.label(s, @tagName(e.priority));
        },
        .turn => if (conn) |c| {
            _ = try s.setNextTag("weak");
            const ss = &c.session;
            try fill(s, if (ss.canceling) "Canceling..." else if (ss.running) "Working..." else if (ss.last_stop) |why| switch (why) {
                .end_turn => "Done.",
                .max_tokens => "Stopped: the agent reached its most tokens.",
                .max_turn_requests => "Stopped: the agent reached its most requests in a turn.",
                .refusal => "The agent refused.",
                .cancelled => "Canceled.",
                .other => "Ended.",
            } else "");
        },
        .prompt => out = try prompt(s, conn, st, tab),
    }
    out.pressed = out.pressed or s.signalFromBox(box).pressed();
    return out;
}

/// `p` from the project's folder where it is in it.
fn shortPath(fr: *const Frame, p: []const u8) []const u8 {
    const root = if (fr.projects.current) |*pr| pr.root else return p;
    if (!files.within(root, p)) return p;
    return p[std.mem.trimEnd(u8, root, "\\/").len + 1 ..];
}

fn same(a: ?types.PermissionOption, b: types.PermissionOption) bool {
    const x = a orelse return false;
    return std.mem.eql(u8, x.id, b.id);
}

/// A label filling what is left of the row.
fn fill(s: *core.State, text: []const u8) core.Error!void {
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try widgets.label(s, text);
}

/// A button labeled `label`, keyed by `key`, the tab and `n`; whether it
/// was clicked.
fn button(s: *core.State, label: []const u8, key: []const u8, tab: u64, n: usize) core.Error!bool {
    _ = try s.setNext(.pref_width, .textDim(1, 1));
    const sig = try widgets.button(s, try s.buildArena().print("{s}###{s}_{d}_{d}", .{ label, key, tab, n }));
    return sig.clicked();
}

fn heading(s: *core.State, conn: ?*Connection, st: *TabState, tab: u64) core.Error!Outcome {
    const arena = s.buildArena();
    var out: Outcome = .{};
    const c = conn orelse {
        _ = try s.setNextTag("weak");
        try fill(s, "No agent runs in this tab.");
        return out;
    };
    const who = if (c.agent.title.len != 0) c.agent.title else if (c.agent.name.len != 0) c.agent.name else "The agent";
    const state: []const u8 = switch (c.state) {
        .starting => "starting",
        .logging_in => "wants a login",
        .ready => if (c.session.running) "working" else "ready",
        .ended => if (c.end) |e| switch (e) {
            .exited => |code| try arena.print("ended with exit code {d}", .{code}),
            .killed => "ended",
            .stopped => "stopped",
            .failed => |err| try arena.print("could not start: {t}", .{err}),
        } else "ended",
    };
    try fill(s, try arena.print("{s} {s}, {s}", .{ who, c.agent.agent_version, state }));
    if (c.session.running and !c.session.canceling and c.state == .ready) {
        if (try button(s, "Cancel", "agent_cancel", tab, 0)) out.action = .cancel;
    }
    if (try button(s, "Restart", "agent_restart", tab, 0)) out.action = .restart;
    if (try button(s, if (st.show_log) "Hide Log" else "Show Log", "agent_log", tab, 0)) out.action = .toggle_log;
    return out;
}

fn prompt(s: *core.State, conn: ?*Connection, st: *TabState, tab: u64) core.Error!Outcome {
    const c = conn orelse return .{};
    if (c.state != .ready) return .{};
    _ = try s.setNext(.pref_width, s.em(6, 1));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, "Prompt");
    // the line edit's navigating parent, as the Git view's message
    _ = try s.setNext(.focus_hot, .on);
    _ = try s.setNext(.focus_active, .on);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const nav = try s.buildBoxFromPrint(flag.default_focus_nav_y, "###agent_prompt_nav_{d}", .{tab});
    _ = try s.push(.parent, nav);
    defer _ = s.pop(.parent);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    const sig = try widgets.lineEdit(s, &st.edit, st.prompt_buf[0..st.prompt_len], try s.buildArena().print("###agent_prompt_{d}", .{tab}));
    var editing = sig.box.has(flag.clip);
    // a click starts typing, as in a chat's prompt, not only a double click
    if (!editing and (sig.pressed() or st.begin_edit)) {
        widgets.beginEdit(s, &st.edit, st.prompt_buf[0..st.prompt_len], sig.box.key);
        s.is_animating = true;
        editing = true;
    }
    st.begin_edit = false;
    if (editing or sig.committed()) {
        const t = st.edit.text();
        st.prompt_len = @min(t.len, st.prompt_buf.len);
        @memcpy(st.prompt_buf[0..st.prompt_len], t[0..st.prompt_len]);
    }
    return .{ .editing = editing, .pressed = sig.pressed(), .action = if (sig.committed()) .prompt else null };
}
