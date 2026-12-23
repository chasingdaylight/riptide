//! What the designer asks when a tab control is added or moved over
//! controls already on the form: whether they go onto its page shown, asked
//! each time (emanspeaks, 2026-12-22; #392). A control is under a tab control
//! as `pages.follow` puts it on one: by its top left corner.

const std = @import("std");

const Form = @import("../form/Form.zig");
const Session = @import("Session.zig");

const Allocator = std.mem.Allocator;
const Control = Form.Control;
const form_pages = Form.pages;

pub const Question = struct {
    /// The tab control, by its ID, and its page shown, counted from 1
    tab: u32,
    page: u16,
    /// The controls it came over, by their IDs, in the rows' order
    controls: []const u32,

    pub fn deinit(self: *const Question, gpa: Allocator) void {
        gpa.free(self.controls);
    }
};

/// The question to ask after a change to the selected controls, with
/// `before` the controls as they were: the first selected tab control that
/// came over controls not on its pages, and those; null for none. A tab
/// control that was not in `before`, or had no pages there, came over all
/// it covers: it was added, or has just been given its first pages.
pub fn after(gpa: Allocator, session: *const Session, before: []const Control) Allocator.Error!?Question {
    const controls = session.controls.items;
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    for (session.selection.items.items) |t| {
        if (controls[t].kind != .tabs or controls[t].pages.len == 0 or !session.shown(t)) continue;
        const then = if (indexOf(before, controls[t].id)) |bt| (if (before[bt].pages.len != 0) bt else null) else null;
        for (controls, 0..) |*c, i| {
            if (!covers(controls, t, i)) continue;
            if (then) |bt| if (indexOf(before, c.id)) |bi| if (covers(before, bt, bi)) continue;
            try found.append(gpa, c.id);
        }
        if (found.items.len != 0) return .{ .tab = controls[t].id, .page = session.shownPage(t), .controls = try found.toOwnedSlice(gpa) };
    }
    return null;
}

/// Whether the control at `index` is under the tab control at `tab` but on
/// none of its pages: beside it, on the page it is on or on the form, with
/// its top left corner on it. A status bar and a tab control that holds it are not.
pub fn covers(controls: []const Control, tab: usize, index: usize) bool {
    const t = &controls[tab];
    const c = &controls[index];
    if (index == tab or c.kind.info().bottom) return false;
    if (c.page != t.page or !std.mem.eql(u8, c.tab, t.tab)) return false;
    if (form_pages.within(controls, tab, index)) return false;
    return Session.rect(t).contains(c.x, c.y);
}

/// Puts the controls of `q` that are still under its tab control onto the
/// page it asked about, as one change; none when the form changed so that
/// none is
pub fn accept(session: *Session, q: *const Question) Allocator.Error!void {
    const controls = session.controls.items;
    const t = indexOf(controls, q.tab) orelse return;
    if (q.page > controls[t].pages.len) return;
    try session.mark();
    for (q.controls) |id| {
        const i = indexOf(controls, id) orelse continue;
        if (!covers(controls, t, i)) continue;
        controls[i].tab = controls[t].name;
        controls[i].page = q.page;
    }
    try session.commit();
}

/// The question in words, in `arena`; null when its tab control is gone
pub fn words(arena: Allocator, session: *const Session, q: *const Question) Allocator.Error!?[]const u8 {
    const controls = session.controls.items;
    const t = indexOf(controls, q.tab) orelse return null;
    if (q.page == 0 or q.page > controls[t].pages.len) return null;
    const page = controls[t].pages[q.page - 1];
    if (q.controls.len == 1) if (indexOf(controls, q.controls[0])) |i| {
        return try arena.print("Put {s} on page \"{s}\" of {s}?", .{ controls[i].name, page, controls[t].name });
    };
    return try arena.print("Put the {d} controls under {s} on its page \"{s}\"?", .{ q.controls.len, controls[t].name, page });
}

fn indexOf(controls: []const Control, id: u32) ?usize {
    for (controls, 0..) |*c, i| if (c.id == id) return i;
    return null;
}
