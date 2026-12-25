//! The pages of the form's tab controls as the designer shows them: one
//! page of each at a time, chosen by a click on its tab, and only the
//! controls on it, and on the tab controls shown there. A control placed on
//! a tab control goes on the page shown.

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");

const form_pages = Form.pages;

pub const PagesError = error{ InvalidUtf8, PageInUse, OutOfMemory };

/// The page the designer shows of the tab control at `index`, counted from 1
pub fn shownPage(session: *const Session, index: usize) u16 {
    const tab = &session.controls.items[index];
    const page = session.shown_pages.get(tab.id) orelse 1;
    return @intCast(@max(1, @min(page, tab.pages.len)));
}

/// Shows `page` of the tab control at `index`; the controls no longer shown
/// leave the selection
pub fn showPage(session: *Session, index: usize, page: u16) error{OutOfMemory}!void {
    try session.shown_pages.put(session.gpa, session.controls.items[index].id, page);
    var k: usize = 0;
    const items = session.selection.items.items;
    for (items) |i| {
        if (!shown(session, i)) continue;
        items[k] = i;
        k += 1;
    }
    session.selection.items.shrinkRetainingCapacity(k);
}

/// Whether the designer shows the control at `index`: it is on no page, or
/// on the page shown of its tab control, which the designer shows
pub fn shown(session: *const Session, index: usize) bool {
    const controls = session.controls.items;
    var at = index;
    // a loop of pages, which the designer never makes, ends the walk
    for (controls) |_| {
        const tab = form_pages.tabOf(controls, at) orelse return true;
        if (shownPage(session, tab) != controls[at].page) return false;
        at = tab;
    }
    return false;
}

/// Puts the control at `index` on the page shown of the topmost tab
/// control shown that its top left corner is on, or on no page. A tab
/// control never goes on a page of itself or of one on its pages.
pub fn follow(session: *Session, index: usize) void {
    put(session, index, &.{}, .any);
}

/// As `follow`, for a control moved or copied: never onto a page of a tab control that the one at
/// `index` takes along (`holders` says for each control which takes it, null for none), and a group
/// box or a tab control only onto a page of a larger one, or where it is already, so that a copy
/// beside what it was copied from does not go into it
pub fn followBut(session: *Session, index: usize, holders: []const ?usize) void {
    put(session, index, holders, .larger);
}

fn put(session: *Session, index: usize, holders: []const ?usize, onto: enum { any, larger }) void {
    const controls = session.controls.items;
    const control = &controls[index];
    if (control.kind.info().bottom) return;
    var under: ?usize = null;
    for (controls, 0..) |*tab, i| {
        if (tab.kind != .tabs or tab.pages.len == 0 or i == index or !shown(session, i)) continue;
        if (!Session.rect(tab).contains(control.x, control.y) or form_pages.within(controls, i, index)) continue;
        if (goesWith(holders, i, index)) continue;
        const container = control.kind == .tabs or control.kind == .groupbox;
        if (onto == .larger and container and area(tab) <= area(control) and form_pages.tabOf(controls, index) != i) continue;
        if (under) |u| if (!form_pages.over(controls, i, u)) continue;
        under = i;
    }
    const name = if (under) |u| controls[u].name else "";
    const page = if (under) |u| shownPage(session, u) else 0;
    if (control.page == page and std.mem.eql(u8, control.tab, name)) return;
    control.tab = name;
    control.page = page;
}

fn area(control: *const Form.Control) i64 {
    return @as(i64, control.width) * control.height;
}

/// Whether the control at `index` is taken along by the one at `by`, at any depth
pub fn goesWith(holders: []const ?usize, index: usize, by: usize) bool {
    var at = index;
    for (holders) |_| {
        at = holders[at] orelse return false;
        if (at == by) return true;
    }
    return false;
}

/// Points the controls on the pages of the tab control that was named `old` to `new`
pub fn renamed(session: *Session, old: []const u8, new: []const u8) void {
    for (session.controls.items) |*control| {
        if (control.page != 0 and std.mem.eql(u8, control.tab, old)) control.tab = new;
    }
}

/// Gives the tab control at `index` the pages `titles`, as one change;
/// none may go that a control is on
pub fn setPages(session: *Session, index: usize, titles: []const []const u8) PagesError!void {
    const tab = &session.controls.items[index];
    for (titles) |title| if (!std.unicode.utf8ValidateSlice(title)) return error.InvalidUtf8;
    for (session.controls.items) |*control| {
        if (control.page > titles.len and std.mem.eql(u8, control.tab, tab.name)) return error.PageInUse;
    }
    if (Form.samePages(tab.pages, titles)) return;
    const arena = session.arena.allocator();
    const copy = try arena.alloc([]const u8, titles.len);
    for (titles, copy) |title, *c| c.* = try arena.dupe(u8, title);
    tab.pages = copy;
    try session.commitKept();
}

/// The index of the tab control whose page `control` is on, if it is on one
pub fn tabOf(session: *const Session, control: *const Form.Control) ?usize {
    if (control.page == 0) return null;
    for (session.controls.items, 0..) |*tab, i| {
        if (tab.kind == .tabs and std.mem.eql(u8, tab.name, control.tab)) return i;
    }
    return null;
}

/// The indices of the controls from the topmost down, as the designer
/// stacks them (`Form.pages.over`); allocated with the session's allocator
pub fn stacking(session: *const Session) error{OutOfMemory}![]usize {
    return form_pages.stack(session.gpa, session.controls.items);
}
