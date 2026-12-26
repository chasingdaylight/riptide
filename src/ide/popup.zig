//! A question asked over the whole window, answered Yes or No, inside the
//! window rather than in a message box: the designer's question of a tab
//! control put over controls (emanspeaks, 2026-12-22; #392) and of a
//! group box deleted with controls in it (emanspeaks, 2026-12-25; #755), the Git
//! view's before it discards, deletes, skips or aborts (#384, #719, #742), and a text tab's of a
//! linked step (#146), a text tab's of its file changed on disk (#443), and
//! an agent's before it controls the debugger (#463) or saves a file with
//! changes not saved (#464), an ACP agent's before it reads or writes a
//! file it asks about (#467), the Agent Changes view's before it puts a
//! file back (#458), the shield's before a project is trusted or no longer
//! is (#588), the Sessions view's before one with texts not saved is
//! deleted (#896), and the window's before it closes with live processes
//! (#611).
//!
//! After the popup of `rd_window_frame` and its accept and cancel commands
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools; with Yes and No for OK and Cancel,
//! and a panel of a fixed size, centered.

const std = @import("std");
const Design = @import("../designer/Design.zig");
const agent_changes_view = @import("agents/changes_view.zig");
const design_commands = @import("design_commands.zig");
const disk_changes = @import("disk_changes.zig");
const exit_question = @import("exit_question.zig");
const Frame = @import("Frame.zig");
const git_actions = @import("git_actions.zig");
const linked_undo = @import("linked_undo.zig");
const remove_question = @import("../designer/remove_question.zig");
const Session = @import("../designer/Session.zig");
const sessions_view = @import("sessions_view.zig");
const trust = @import("trust.zig");
const ui = @import("../ui/__root__.zig");

const Bounds = core.Bounds;
const State = core.State;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;

pub const Answer = enum { yes, no, more };

/// The words on the buttons: Return's, the one no key gives, and Escape's.
pub const Labels = struct { yes: []const u8 = "Yes", more: ?[]const u8 = null, no: []const u8 = "No" };

const detail = "On a page, a control is drawn over the tab control and moves with it.";

/// The form whose question is asked, if one is: the first with one.
pub fn asking(fr: *const Frame) ?*Design {
    for (fr.designs.list.items) |e| if (e.design()) |d| if (d.asking()) return d;
    return null;
}

/// Whether a question is asked.
pub fn open(fr: *const Frame) bool {
    return fr.exit_question.asked != null or asking(fr) != null or fr.git_writes.asking != null or fr.link_asked != null or fr.disk_asked != null or fr.trust.asked != null or fr.sessions.asked != null or fr.agent_changes.asking != null or fr.mcp.asked() != null or fr.claude_ide.core.asked() != null or fr.acp.asked() != null;
}

/// Asks the window's question before it closes (`exit_question.zig`), if
/// any, else that of the form `asking` gives, else the Git
/// view's, else a text tab's (`linked_undo.zig`, then `disk_changes.zig`),
/// else the shield's (`trust.zig`), else the Sessions view's
/// (`sessions_view.zig`), else the Agent Changes view's
/// (`agents/changes_view.zig`), else an
/// agent's call's (`agents/Question.zig`), over `window`, first in the
/// frame so that it takes the events first; an answer given goes to the
/// form, to git, to the files or to the call.
pub fn build(fr: *Frame, s: *State, window: Bounds) core.Error!void {
    if (fr.exit_question.asked != null) return exit_question.build(fr, s, window);
    const d = asking(fr) orelse {
        if (fr.git_writes.asking == null) {
            if (fr.link_asked != null) return linked_undo.build(fr, s, window);
            if (fr.disk_asked != null) return disk_changes.build(fr, s, window);
            if (fr.trust.asked != null) return trust.build(fr, s, window);
            if (fr.sessions.asked != null) return sessions_view.buildQuestion(fr, s, window);
            if (fr.agent_changes.asking != null) return agent_changes_view.buildQuestion(fr, s, window);
            if (fr.acp.asked()) |q| {
                const answer = try askMore(fr, s, q.title, q.detail, q.more, window) orelse return;
                return fr.acp.answerAsked(switch (answer) {
                    .yes => .yes,
                    .no => .no,
                    .more => .more,
                });
            }
            const mcp = if (fr.mcp.asked() != null) &fr.mcp else &fr.claude_ide.core;
            const q = mcp.asked() orelse return;
            const answer = try ask(fr, s, q.title, q.detail, window) orelse return;
            return mcp.answerAsked(answer == .yes);
        }
        const answer = try ask(fr, s, fr.git_writes.question, fr.git_writes.detail, window) orelse return;
        return git_actions.answer(fr, answer == .yes);
    };
    if (d.remove_asked) |q| return askRemove(fr, s, d, q, window);
    const title = try d.pagesQuestion(s.buildArena()) orelse return d.answerPages(false);
    const answer = try ask(fr, s, title, detail, window) orelse return;
    try d.answerPages(answer == .yes);
}

/// Asks what becomes of the controls in a group box that is deleted or cut:
/// they go with it, they stay, or nothing is done.
fn askRemove(fr: *Frame, s: *State, d: *Design, q: remove_question.Question, window: Bounds) core.Error!void {
    const arena = s.buildArena();
    const title = try remove_question.words(arena, &d.session, q) orelse {
        d.remove_asked = null;
        return;
    };
    const labels: Labels = switch (q) {
        .delete => .{ .yes = "Delete Them", .more = "Leave Them", .no = "Cancel" },
        .cut => .{ .yes = "Cut Them", .more = "Leave Them", .no = "Cancel" },
    };
    const answer = try askWith(fr, s, title, "If left, they stay where they are on the form.", labels, window) orelse return;
    d.remove_asked = null;
    const contents: Session.Contents = switch (answer) {
        .yes => .with,
        .more => .stay,
        .no => return,
    };
    const effect = try design_commands.remove(arena, d, q == .cut, contents);
    if (effect.copy) |text| s.output.clipboard_text = text;
    if (effect.why) |why| fr.setStatus(why);
}

/// `desc` as lines that fit in `max` pixels, so that all of it is seen.
fn wrap(fr: *const Frame, s: *State, desc: []const u8, max: f32) core.Error![]const []const u8 {
    const arena = s.buildArena();
    var out: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, desc, '\n');
    while (it.next()) |line| {
        const cache = s.font_cache orelse return arena.dupe([]const u8, &.{desc});
        try out.appendSlice(arena, try cache.wrappedLines(arena, fr.fonts.main, s.top(.font_size), 0, s.top(.tab_size), line, max));
    }
    return out.items;
}

/// Builds the question `title`, with `desc` under it, over `window`: Yes or
/// Return, No or Escape, the keys only once `fr.popup_keys` lets them; null
/// while it is not answered.
pub fn ask(fr: *Frame, s: *State, title: []const u8, desc: []const u8, window: Bounds) core.Error!?Answer {
    return askMore(fr, s, title, desc, null, window);
}

/// As `ask`, with a third answer, `more`, on a button of its own, which no
/// key gives.
pub fn askMore(fr: *Frame, s: *State, title: []const u8, desc: []const u8, more: ?[]const u8, window: Bounds) core.Error!?Answer {
    return askWith(fr, s, title, desc, .{ .more = more }, window);
}

/// As `ask`, with buttons of other words.
pub fn askWith(fr: *Frame, s: *State, title: []const u8, desc: []const u8, labels: Labels, window: Bounds) core.Error!?Answer {
    const fs = s.top(.font_size);
    // a key meant for something else is eaten, not taken as the answer
    if (!fr.popup_keys.drawn(s.input.now_us)) {
        while (s.slotPress(.accept) or s.slotPress(.cancel)) {}
    }
    const open_t = try s.animate(.fromString(.zero, "popup_t"), 1, .{});
    s.ctxMenuClose();
    var shadow = try s.colorFromName("drop_shadow");
    shadow.a += (1 - shadow.a) * 0.5;
    _ = try s.push(.text_alignment, .center);
    _ = try s.push(.focus_hot, .root);
    _ = try s.push(.focus_active, .root);
    _ = try s.pushTag("floating");
    _ = try s.push(.transparency, 1 - open_t);
    defer {
        _ = s.pop(.transparency);
        _ = s.popTag();
        _ = s.pop(.focus_active);
        _ = s.pop(.focus_hot);
        _ = s.pop(.text_alignment);
    }

    // the whole window darkened, which takes the mouse from what is under it
    _ = try s.pushRect(window);
    _ = try s.setNext(.background_color, shadow);
    const bg = try s.buildBoxFromString(flag.floating | flag.clickable | flag.scroll | flag.default_focus_nav |
        flag.disable_focus_effects | flag.draw_background, "###popup");
    _ = s.popRect();

    // the panel, centered
    const width = @min(fs * 48, window.size().x);
    const lines = try wrap(fr, s, desc, width - fs * 4);
    const extra = if (lines.len > 1) fs * 1.5 * @as(f32, @floatFromInt(lines.len - 1)) else 0;
    const size: core.PointF32 = .{ .x = width, .y = @min(fs * 15 + extra, window.size().y) };
    const c = window.center();
    var answer: ?Answer = null;
    {
        _ = try s.push(.parent, bg);
        defer _ = s.pop(.parent);
        _ = try s.setNextRect(.{ .min = .{ .x = @floor(c.x - size.x / 2), .y = @floor(c.y - size.y / 2) }, .max = .{ .x = @floor(c.x + size.x / 2), .y = @floor(c.y + size.y / 2) } });
        _ = try s.setNext(.child_layout_axis, .y);
        _ = try s.setNext(.blur_size, 10 * open_t);
        try s.pushCornerRadius(fs * 0.5);
        const panel = try s.buildBoxFromString(flag.floating | flag.draw_background | flag.draw_background_blur | flag.draw_border | flag.draw_drop_shadow, "###popup_panel");
        s.popCornerRadius();
        _ = try s.push(.parent, panel);
        defer _ = s.pop(.parent);
        _ = try s.push(.pref_width, .pct(1, 0));
        defer _ = s.pop(.pref_width);
        _ = try s.spacer(s.em(1.5, 1));
        _ = try s.setNext(.font_size, fs * 1.5);
        _ = try s.setNext(.pref_height, s.em(3, 1));
        _ = try widgets.label(s, title);
        for (lines) |line| {
            _ = try s.setNext(.pref_height, s.em(if (lines.len > 1) 1.5 else 3, 1));
            _ = try s.setNextTag("weak");
            _ = try widgets.label(s, line);
        }
        if (lines.len > 1) _ = try s.spacer(s.em(1.5, 1));
        _ = try s.spacer(s.em(1.5, 1));
        _ = try s.setNext(.pref_height, s.em(3.5, 1));
        _ = try s.rowBegin();
        defer _ = s.rowEnd();
        _ = try s.spacer(.pct(1, 0));
        _ = try s.push(.pref_width, s.em(10, 1));
        defer _ = s.pop(.pref_width);
        try s.pushCornerRadius(fs * 0.5);
        defer s.popCornerRadius();
        _ = try s.setNextTag("pop");
        if ((try widgets.button(s, try s.buildArena().print("{s}###popup_yes", .{labels.yes}))).clicked()) answer = .yes;
        _ = try s.spacer(s.em(1, 1));
        if (labels.more) |label| {
            _ = try s.setNext(.pref_width, s.em(16, 1));
            if ((try widgets.button(s, try s.buildArena().print("{s}###popup_more", .{label}))).clicked()) answer = .more;
            _ = try s.spacer(s.em(1, 1));
        }
        if ((try widgets.button(s, try s.buildArena().print("{s}###popup_no", .{labels.no}))).clicked()) answer = .no;
        _ = try s.spacer(.pct(1, 0));
    }
    _ = s.signalFromBox(bg);
    if (answer == null and bg.default_nav_focus_hot_key.isZero() and s.slotPress(.accept)) answer = .yes;
    if (answer == null and s.slotPress(.cancel)) answer = .no;
    if (answer != null) fr.popup_keys.reset();
    return answer;
}
