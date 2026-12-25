//! The Git view's rows and buttons that change the repository (#384): the
//! row of buttons (Commit, Switch Branch, Delete Branch, Fetch, Push, Pull,
//! Stash, Pop Stash), those of what is under way on the branch's row, the commit's message and the new branch's name, as line edits that
//! Return runs; and the buttons on a group's heading, on a file's row and
//! on a hunk's heading in a Git Diff tab.

const std = @import("std");
const git_commands = @import("git_commands.zig");
const git_hunks = @import("git_hunks.zig");
const git_view = @import("git_view.zig");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const status = project_mod.git.status;
const UnderWay = project_mod.git.UnderWay;

/// What a row's widgets did.
pub const Outcome = struct { editing: bool = false, pressed: bool = false };

/// The row of buttons, the message's or the new branch's.
pub fn build(fr: *Frame, s: *core.State, st: *git_view.TabState, r: anytype, tab: u64) core.Error!Outcome {
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    defer _ = s.rowEnd();
    _ = try s.spacer(s.em(0.5, 1));
    switch (r) {
        .buttons => {
            const names = [_][]const u8{ "git_commit", "git_switch_branch", "git_delete_branch", "git_fetch", "git_push", "git_pull", "git_stash", "git_stash_pop" };
            return .{ .pressed = try buttons(fr, s, &names, tab, "", fr.git_writes.busy()) };
        },
        .message => return field(fr, s, st, tab, "Message", &st.message_buf, &st.message_len, if (fr.git.under_way) |u| u.message else "", "git_commit"),
        .new_branch => return field(fr, s, st, tab, "New Branch", &st.branch_buf, &st.branch_len, "", "git_create_branch"),
        else => return .{},
    }
}

/// A line edit after its name, kept in `buf`, which Return runs `command`
/// with; `offered` is shown, and edited, while nothing is written.
fn field(fr: *Frame, s: *core.State, st: *git_view.TabState, tab: u64, label: []const u8, buf: []u8, len: *usize, offered: []const u8, command: []const u8) core.Error!Outcome {
    const arena = s.buildArena();
    _ = try s.setNext(.pref_width, s.em(8, 1));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, label);
    // the line edit's navigating parent, as the settings view's; each field
    // has its own, so only the one last pressed has the focus
    const mine = std.mem.eql(u8, st.field, command);
    _ = try s.setNext(.focus_hot, if (mine) .on else .off);
    _ = try s.setNext(.focus_active, if (mine) .on else .off);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const nav = try s.buildBoxFromPrint(flag.default_focus_nav_y, "###git_nav_{s}", .{command});
    _ = try s.push(.parent, nav);
    defer _ = s.pop(.parent);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    const sig = try widgets.lineEdit(s, &st.edit, if (len.* != 0) buf[0..len.*] else offered, try arena.print("###git_{s}", .{command}));
    if (sig.pressed() and !mine) {
        // what was edited before in the shared buffer was the other field's
        s.setAutoFocusActiveKey(.zero);
        st.field = command;
    }
    const editing = sig.box.has(flag.clip);
    // kept as it is typed, for the buttons
    if (editing or sig.committed()) {
        const t = st.edit.text();
        len.* = @min(t.len, buf.len);
        @memcpy(buf[0..len.*], t[0..len.*]);
    }
    if (sig.committed()) try fr.queue.push(command, .{ .tab = tab, .string = buf[0..len.*] });
    return .{ .editing = editing, .pressed = sig.pressed() };
}

/// Continue, Skip and Abort on the branch's row, for what is under way; a
/// merge, which Commit concludes, has Abort alone.
pub fn underWayButtons(fr: *Frame, s: *core.State, kind: UnderWay.Kind, tab: u64) core.Error!void {
    _ = try s.spacer(.pct(1, 0));
    const names: []const []const u8 = if (kind == .merge) &.{"git_abort"} else &.{ "git_continue", "git_skip", "git_abort" };
    _ = try buttons(fr, s, names, tab, "", fr.git_writes.busy());
}

/// The word for what is under way, on its row's buttons.
fn underWayTitle(kind: UnderWay.Kind) []const u8 {
    return switch (kind) {
        .merge => "Merge",
        .rebase => "Rebase",
        .cherry_pick => "Cherry-Pick",
        .revert => "Revert",
    };
}

/// A button's title: its command's name, or a word that fits what it acts on.
fn titleOf(fr: *const Frame, arena: std.mem.Allocator, spec: *const ui.commands.Spec, string: []const u8) std.mem.Allocator.Error![]const u8 {
    // an untracked file's changes are the file
    if (std.mem.eql(u8, spec.name, "git_discard") and string.len != 0 and untracked(fr, string)) return "Delete";
    if (fr.git.under_way) |u| {
        if (std.mem.eql(u8, spec.name, "git_continue")) return arena.print("Continue {s}", .{underWayTitle(u.kind)});
        if (std.mem.eql(u8, spec.name, "git_abort")) return arena.print("Abort {s}", .{underWayTitle(u.kind)});
    }
    return spec.display_name;
}

/// Stage All or Unstage All on a group's heading.
pub fn groupButtons(fr: *Frame, s: *core.State, grp: status.Group, tab: u64) core.Error!void {
    _ = try s.spacer(.pct(1, 0));
    const name: []const u8 = if (grp == .staged) "git_unstage_all" else "git_stage_all";
    _ = try buttons(fr, s, &.{name}, tab, "", fr.git_writes.busy());
}

/// Stage, Unstage, Discard or Delete on a file's row.
pub fn fileButtons(fr: *Frame, s: *core.State, f: status.File, tab: u64) core.Error!void {
    _ = try s.spacer(.pct(1, 0));
    const names: []const []const u8 = switch (f.group) {
        .staged => &.{"git_unstage"},
        .changed, .untracked => &.{ "git_stage", "git_discard" },
        .conflicted => &.{"git_stage"},
    };
    _ = try buttons(fr, s, names, tab, f.path, fr.git_writes.busy());
}

/// Stage Hunk and Discard Hunk, or Unstage Hunk, on the heading of the
/// hunk at line `i` of a diff of `group`.
pub fn hunkButtons(fr: *Frame, s: *core.State, group: status.Group, tab: u64, i: usize) core.Error!void {
    const names: []const []const u8 = switch (group) {
        .staged => &.{"git_unstage_hunk"},
        .changed => &.{ "git_stage_hunk", "git_discard_hunk" },
        .untracked, .conflicted => return,
    };
    _ = try s.spacer(.pct(1, 0));
    _ = try buttons(fr, s, names, tab, try s.buildArena().print("{d}", .{i}), fr.git_writes.busy());
}

/// A button per command of `names`, each queued with `string` for the tab
/// `tab`; whether one was pressed. Disabled while git is busy.
fn buttons(fr: *Frame, s: *core.State, names: []const []const u8, tab: u64, string: []const u8, busy: bool) core.Error!bool {
    const arena = s.buildArena();
    var pressed = false;
    if (busy) _ = try s.pushTag("weak");
    defer if (busy) popTag(s);
    for (names) |n| {
        const spec = ui.commands.Spec.fromName(&git_commands.specs, n) orelse ui.commands.Spec.fromName(&git_hunks.specs, n) orelse continue;
        const title = try titleOf(fr, arena, spec, string);
        _ = try s.setNext(.pref_width, .textDim(1, 1));
        const sig = try widgets.button(s, try arena.print("{s}###{s}_{s}", .{ title, n, string }));
        if (sig.clicked() and !busy) try fr.queue.push(n, .{ .tab = tab, .string = string });
        pressed = pressed or sig.pressed();
    }
    return pressed;
}

fn untracked(fr: *const Frame, path: []const u8) bool {
    for (fr.git.status.files) |f| if (f.group == .untracked and std.mem.eql(u8, f.path, path)) return true;
    return false;
}

fn popTag(s: *core.State) void {
    _ = s.popTag();
}
