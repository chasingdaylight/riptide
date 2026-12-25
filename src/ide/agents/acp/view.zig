//! The Agent view (#467; "The Agent Client Protocol, as the other path"
//! in the design): an agent's session in rows (`rows.zig`), as the Git
//! view's, the newest at the bottom and followed while the view is at the
//! bottom: its heading with Cancel, Restart and Show Log; the agent's
//! options (`options.zig`); the transcript,
//! each tool call with its diff in the Git Diff tab's rows and its
//! permission request as buttons, Accept and Reject on a diff's first row
//! (#456) and on each hunk's heading (#525, `hunks.zig`); the plan; and the prompt, a line edit that Return sends. What a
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
const hunks = @import("hunks.zig");
const hunk_buttons = @import("hunk_buttons.zig");
const rows_mod = @import("rows.zig");
const slash = @import("slash.zig");
const again = @import("again.zig");
const attach = @import("attach.zig");
const attachments = @import("attachments.zig");
const logins = @import("logins.zig");
const options = @import("options.zig");
const heading_mod = @import("heading.zig");
const markdown_row = @import("markdown_row.zig");
const parts = @import("view_parts.zig");
const prompt_mod = @import("prompt.zig");
const terminals = @import("terminals.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Tab = ui.panels.Tab;
const Row = rows_mod.Row;
const types = rstd.acp.types;
const fnt = rstd.rgl.font.cache;
const Action = parts.Action;
const Outcome = parts.Outcome;
const button = parts.button;
const fill = parts.fill;

pub const TabState = parts.TabState;

pub const name = Agents.view_name;

/// The agent's name with the title it gave the session (#538), and a mark
/// while it asks.
pub fn title(arena: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8 {
    const base = if (tab.expr.len != 0) tab.expr else "Agent";
    const p = user orelse return base;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const c = fr.acp.connection(tab.id) orelse return base;
    if (c.session.asked.items.len != 0) return arena.print("{s}: asks", .{base});
    if (c.session.title.len != 0) return arena.print("{s}: {s}", .{ base, try terminals.plain(arena, c.session.title) });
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
    const terms = if (conn) |c| try terminals.shown(arena, fr, c) else &.{};
    var fonts: markdown_row.Fonts = .{ .s = s, .fr = fr };
    const rows = try rows_mod.build(arena, conn, diffs, .{
        .ctx = &wrap_ctx,
        .func = wrapLine,
        .texts = if (t) |x| &x.texts else null,
        .look = fonts.look(),
        .measure = fonts.measure(wrap_ctx.max),
        .colorer = fonts.colorer(),
    }, .{
        .agents = names.items,
        .last = if (again.last(fr, ctx.tab)) |l| l.title else null,
        .failed = if (t) |x| x.failed else "",
        .show_log = st.show_log,
        .unfolded = st.unfolded[0..st.unfolded_len],
        .attachments = if (t) |x| x.attachments.items.items.len else 0,
        .terminals = terms,
        .prompt = st.prompt_buf[0..st.prompt_len],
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
    if (focused) {
        fr.acp.last_tab = ctx.tab.id;
        fr.last_agent_tab = ctx.tab.id;
    }
    // focus arriving starts the prompt, unless a request waits for Return
    // a view not built at the last build was not focused then
    const was_focused = st.was_focused and st.last_build + 1 == s.build_index;
    st.last_build = s.build_index;
    if (focused and !was_focused) st.begin_edit = if (conn) |c| c.session.asked.items.len == 0 else true;
    if (!focused) st.begin_edit = false;
    st.was_focused = focused;
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    var action: ?Action = null;
    if (focused) if (conn) |c| if (try prompt_mod.completes(s, c, st)) |k| {
        action = .{ .complete = k };
    };
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const out = try row(fr, s, conn, st, terms, rows[index], index, i + 1 == st.cursor[1], ctx.tab.id);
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
    // the hunks rejected stay so
    if (hasDiff(&c.session.tools.items[tool])) return .{ .decide = .{ .tool = try arena.dupe(u8, id), .what = .accepted } };
    return .{ .choose = .{ .tool = try arena.dupe(u8, id), .option = try arena.dupe(u8, o.id) } };
}

fn hasDiff(t: *const rstd.acp.Session.Tool) bool {
    for (t.content) |x| if (x == .diff) return true;
    return false;
}

fn act(fr: *Frame, st: *TabState, tab: *const Tab, conn: ?*Connection, a: Action, arena: Allocator) Allocator.Error!void {
    switch (a) {
        .start => |n| try fr.acp.start(fr, tab.id, n, .none),
        .restart => try fr.acp.start(fr, tab.id, tab.expr, .none),
        .again => if (again.last(fr, tab)) |l| try fr.acp.start(fr, tab.id, tab.expr, l),
        .toggle_log => st.show_log = !st.show_log,
        .unfold => |m| if (st.unfolded_len < st.unfolded.len) {
            st.unfolded[st.unfolded_len] = m;
            st.unfolded_len += 1;
        },
        .paste_image => try fr.queue.push("attach_clipboard_image_to_agent", .{ .tab = tab.id }),
        .detach => |k| if (fr.acp.of(tab.id)) |x| x.attachments.remove(k),
        .set_option => |id| {
            fr.acp.last_tab = tab.id;
            try fr.queue.push("set_agent_option", .{ .tab = tab.id, .string = id });
        },
        .complete => |k| if (conn) |c| if (k < c.session.commands.len) parts.setPrompt(st, try slash.completed(arena, c.session.commands[k])),
        .show_tab => |id| if (fr.tree.tabFromId(id)) |t| {
            fr.tree.focusTab(t.panel, t);
            fr.tree.focusPanel(t.panel);
        },
        .open => |o| try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}", .{ o.path, o.line }) }),
        .decide => |d| if (conn) |c| if (fr.acp.of(tab.id)) |t| {
            if (try hunks.decide(t, c, d.tool, d.hunk, d.what, arena)) fr.setStatus("The agent is told of the hunks kept with the next prompt");
        },
        .login, .retry, .cancel, .choose, .prompt => {
            const c = conn orelse return;
            switch (a) {
                .login => |m| if (m < c.agent.auth_methods.len) switch (c.agent.auth_methods[m].kind) {
                    .terminal => logins.begin(fr, c, m),
                    else => try c.login(c.agent.auth_methods[m].id),
                },
                .retry => try c.retry(),
                .cancel => try c.cancel(),
                .choose => |ch| try c.choose(ch.tool, ch.option),
                .prompt => {
                    // the prompt stays the place typed into
                    st.begin_edit = true;
                    const text = std.mem.trim(u8, st.prompt_buf[0..st.prompt_len], " \t");
                    const list = if (fr.acp.of(tab.id)) |x| &x.attachments else return;
                    const items = list.items.items;
                    if (text.len == 0 and items.len == 0) return;
                    const takes: attachments.Takes = .{ .image = c.agent.image, .embedded = c.agent.embedded_context };
                    if (!takes.image and list.hasImage()) return fr.setStatus("The agent takes no images: remove the image to send the prompt.");
                    if (!c.canPrompt()) return fr.setStatus("The agent is busy: wait for its answer, or cancel the turn.");
                    if (try c.promptBlocks(try attachments.blocks(arena, text, items, takes, attach.reader(fr)), try attachments.shown(arena, text, items))) {
                        st.prompt_len = 0;
                        st.at_end = true;
                        list.clear();
                    }
                },
                else => {},
            }
        },
    }
}

fn row(fr: *Frame, s: *core.State, conn: ?*Connection, st: *TabState, terms: []const rows_mod.Terminal, r: Row, i: usize, selected: bool, tab: u64) core.Error!Outcome {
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
        var action = if (l.kind == .hunk) try hunk_buttons.build(s, tt, c, t, .{ .content = d.content, .index = hunk_buttons.hunkOf(lines, d.line) }, df, i) else null;
        const sig = git_diff_view.endLine(s, box);
        if (action == null and sig.clicked() and l.at != 0) action = .{ .open = .{ .path = try arena.dupe(u8, df.path), .line = l.at } };
        return .{ .pressed = sig.pressed(), .action = action };
    }
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const clickable = switch (r) {
        .location, .command => true,
        .md => |x| x.fold,
        else => false,
    };
    // the prompt's key keeps its editing as rows come above it
    const key = if (r == .prompt) std.math.maxInt(usize) else i;
    const box = try s.buildBoxFromPrint((if (clickable) flag.clickable | flag.draw_hot_effects else 0) | (if (selected) flag.draw_background else 0), "##agent_row_{d}_{d}", .{ tab, key });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.spacer(s.em(0.5, 1));
    var out: Outcome = .{};
    switch (r) {
        .heading => out = try heading_mod.heading(s, conn, st, tab),
        .settings => |first| if (conn) |c| {
            if (try options.buttons(s, c, first, tab)) |id| out.action = .{ .set_option = id };
        },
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
            if (method.kind == .terminal and logins.offered(c.argv[0])) {
                const text = if (method.description.len != 0) try arena.print("{s}: {s}", .{ method.name, method.description }) else method.name;
                try fill(s, if (c.term_login != null) try arena.print("{s} (in a terminal)", .{text}) else text);
                if (try button(s, if (c.term_login != null) "Show" else "Log In", "agent_login", tab, m)) out.action = .{ .login = m };
                if (try button(s, "Try Again", "agent_retry", tab, m)) out.action = .retry;
            } else if (method.kind == .terminal) {
                const cmd = try std.mem.join(arena, " ", method.args);
                try fill(s, try arena.print("{s}: run the agent with {s} in a terminal, then try again.", .{ method.name, cmd }));
                if (try button(s, "Try Again", "agent_retry", tab, m)) out.action = .retry;
            } else {
                try fill(s, if (method.description.len != 0) try arena.print("{s}: {s}", .{ method.name, method.description }) else method.name);
                if (try button(s, "Log In", "agent_login", tab, m)) out.action = .{ .login = m };
            }
        },
        .again => |t| {
            try fill(s, if (t.len != 0) try arena.print("The last session here: {s}", .{try terminals.plain(arena, t)}) else "This tab had a session before.");
            if (try button(s, "Continue", "agent_again", tab, 0)) out.action = .again;
        },
        .start => |n| {
            try fill(s, try arena.print("{s} is not running.", .{n}));
            if (try button(s, try arena.print("Start {s}", .{n}), "agent_start", tab, i)) out.action = .{ .start = n };
        },
        .gap, .diff_line => {},
        .text => |x| {
            _ = try s.setNextTag("weak");
            try fill(s, try arena.print("> {s}", .{x}));
        },
        .md => |x| {
            try markdown_row.line(fr, s, x.line, x.thought != null);
            if (x.fold) {
                _ = try s.setNext(.pref_width, .textDim(1, 1));
                _ = try s.setNextTag("weak");
                _ = try widgets.label(s, "...");
                if (s.signalFromBox(box).clicked()) if (x.thought) |m| {
                    out.action = .{ .unfold = m };
                };
            }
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
        .terminal => |k| {
            const t = terms[k];
            _ = try s.spacer(s.em(1, 1));
            _ = try s.setNext(.font, fr.fonts.code);
            try fill(s, t.command);
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            _ = try s.setNextTag("weak");
            _ = try widgets.label(s, t.state);
            if (t.tab != 0 and try button(s, "Show", "agent_terminal", tab, i)) out.action = .{ .show_tab = t.tab };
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
                if (yes != null and try button(s, "Accept", "agent_accept", tab, i)) out.action = .{ .decide = .{ .tool = try arena.dupe(u8, t.id), .what = .accepted } };
                if (no != null and try button(s, "Reject", "agent_reject", tab, i)) out.action = .{ .decide = .{ .tool = try arena.dupe(u8, t.id), .what = .rejected } };
            }
        },
        .options => |k| if (conn) |c| {
            const t = &c.session.tools.items[k];
            const asked = c.session.askedAbout(t.id) orelse return .{};
            // with a diff, its Accept and Reject stand for the first of each
            const has_diff = hasDiff(t);
            try fill(s, if (has_diff) "The agent asks to make the change above." else "The agent asks:");
            const yes = if (has_diff) rows_mod.firstOf(asked.options, &.{ .allow_once, .allow_always }) else null;
            const no = if (has_diff) rows_mod.firstOf(asked.options, &.{ .reject_once, .reject_always }) else null;
            for (asked.options, 0..) |o, n| {
                if (same(yes, o) or same(no, o)) continue;
                if (try button(s, o.name, "agent_option", tab, i * 64 + n)) out.action = .{ .choose = .{ .tool = try arena.dupe(u8, t.id), .option = try arena.dupe(u8, o.id) } };
            }
        },
        .plan_heading => |k| if (conn) |c| {
            const file = switch (c.session.plans.items[k].value.content) {
                .markdown => |m| m.path,
                .items => null,
            };
            _ = try s.setNextTag("weak");
            try fill(s, if (file) |f| try arena.print("Plan ({s})", .{shortPath(fr, f)}) else "Plan");
            if (file) |f| if (try button(s, "Open", "agent_plan", tab, k)) {
                out.action = .{ .open = .{ .path = try arena.dupe(u8, f), .line = 1 } };
            };
        },
        .said => |k| if (conn) |c| {
            const n = c.session.notices.items[k].value;
            _ = try s.setNextTag(switch (n.severity) {
                .@"error" => "bad",
                .warning => "pop",
                .info, .other => "weak",
            });
            try fill(s, if (n.description.len != 0) try arena.print("{s}: {s}", .{ n.title, n.description }) else n.title);
        },
        .command => |k| if (conn) |c| {
            const x = c.session.commands[k];
            _ = try s.spacer(s.em(6, 1));
            _ = try s.setNext(.pref_width, .textDim(1, 1));
            _ = try widgets.label(s, try slash.label(arena, x));
            _ = try s.setNextTag("weak");
            try fill(s, x.description);
            if (s.signalFromBox(box).clicked()) out.action = .{ .complete = k };
        },
        .plan => |k| if (conn) |c| {
            const e = c.session.plans.items[k.plan].value.content.items[k.entry];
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
        .prompt => out = try prompt_mod.prompt(fr, s, conn, st, tab),
        .attachment => |k| out = try prompt_mod.attachment(fr, s, k, tab),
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
