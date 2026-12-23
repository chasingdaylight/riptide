//! The Agent view's prompt (#467): a line edit that Return sends, typed
//! into on a single click or as the focus comes to the view; and above it
//! the attachments it carries (#539), each with Remove.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const Connection = @import("Connection.zig");
const attachments = @import("attachments.zig");
const parts = @import("view_parts.zig");
const slash = @import("slash.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Outcome = parts.Outcome;
const TabState = parts.TabState;

pub fn prompt(s: *core.State, conn: ?*Connection, st: *TabState, tab: u64) core.Error!Outcome {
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
    if (st.retype or !editing and (sig.pressed() or st.begin_edit)) {
        widgets.beginEdit(s, &st.edit, st.prompt_buf[0..st.prompt_len], sig.box.key);
        if (st.retype) st.edit.mark = st.edit.cursor;
        s.is_animating = true;
        editing = true;
    }
    st.begin_edit = false;
    st.retype = false;
    if (editing or sig.committed()) {
        const t = st.edit.text();
        // the commands above follow what is typed at the next build
        if (!std.mem.eql(u8, t, st.prompt_buf[0..st.prompt_len])) s.is_animating = true;
        st.prompt_len = @min(t.len, st.prompt_buf.len);
        @memcpy(st.prompt_buf[0..st.prompt_len], t[0..st.prompt_len]);
    }
    st.editing = editing;
    return .{ .editing = editing, .pressed = sig.pressed(), .action = if (sig.committed()) .prompt else null };
}

/// The slash command that Tab, eaten here, completes: the first the text
/// typed may mean. Asked before the rows, whose list would take the key.
pub fn completes(s: *core.State, c: *const Connection, st: *const TabState) core.Error!?usize {
    if (!st.editing) return null;
    const found = try slash.matches(s.buildArena(), c.session.commands, st.prompt_buf[0..st.prompt_len]);
    if (found.len == 0) return null;
    const ef = core.event_flag;
    var it: ?*core.EventNode = null;
    while (s.nextEvent(it)) |n| {
        it = n;
        // Tab moves on to the next field, as the editor's completion list has it
        if (n.v.kind != .navigate or n.v.flags & ef.secondary == 0 or n.v.flags & ef.explicit_directional != 0) continue;
        if (n.v.delta_unit != .char or n.v.delta_2s32.y <= 0) continue;
        s.eatEvent(n);
        return found[0];
    }
    return null;
}

/// The attachment `k` of the tab's prompt, by its name and path, with
/// Remove.
pub fn attachment(fr: *Frame, s: *core.State, k: usize, tab: u64) core.Error!Outcome {
    const t = fr.acp.of(tab) orelse return .{};
    const list = t.attachments.items.items;
    if (k >= list.len) return .{};
    const arena = s.buildArena();
    _ = try s.setNext(.pref_width, s.em(6, 1));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, "Attached");
    try parts.fill(s, try arena.print("@{s}   {s}", .{ try attachments.name(arena, list[k]), list[k].path }));
    if (try parts.button(s, "Remove", "agent_detach", tab, k)) return .{ .action = .{ .detach = k } };
    return .{};
}
