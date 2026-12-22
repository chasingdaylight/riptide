//! The pages of the form's tab controls as the designer shows them: one
//! page of each at a time, chosen by a click on its tab, and only the
//! controls on it. A control placed on a tab control goes on the page shown.

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");

pub const PagesError = error{ InvalidUtf8, PageInUse, OutOfMemory };

/// The page the designer shows of the tab control at `index`, counted from 1
pub fn shownPage(session: *const Session, index: usize) u16 {
    const tab = &session.controls.items[index];
    const page = session.shown_pages.get(tab.id) orelse 1;
    return @intCast(@max(1, @min(page, tab.pages.len)));
}

/// Shows `page` of the tab control at `index`; the controls on its other
/// pages leave the selection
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
/// on the page shown of its tab control
pub fn shown(session: *const Session, index: usize) bool {
    const control = &session.controls.items[index];
    const tab = tabOf(session, control) orelse return true;
    return shownPage(session, tab) == control.page;
}

/// The index of the tab control `name` names, if one has it
fn tabNamed(session: *const Session, name: []const u8) ?usize {
    const at = session.current().find(name) orelse return null;
    return if (session.controls.items[at].kind == .tabs) at else null;
}

/// Puts the control at `index` on the page shown of the topmost tab
/// control its top left corner is on, or on no page
pub fn follow(session: *Session, index: usize) void {
    const control = &session.controls.items[index];
    if (control.kind == .tabs or control.kind.info().bottom) return;
    var name: []const u8 = "";
    var page: u16 = 0;
    var i = session.controls.items.len;
    while (i > 0) {
        i -= 1;
        const tab = &session.controls.items[i];
        if (tab.kind != .tabs or tab.pages.len == 0 or !Session.rect(tab).contains(control.x, control.y)) continue;
        name = tab.name;
        page = shownPage(session, i);
        break;
    }
    if (control.page == page and std.mem.eql(u8, control.tab, name)) return;
    control.tab = name;
    control.page = page;
}

/// The controls on the pages of the tab control named `name`, by index
pub fn onPages(session: *const Session, name: []const u8, out: *std.ArrayList(usize)) error{OutOfMemory}!void {
    for (session.controls.items, 0..) |*control, i| {
        if (control.page != 0 and std.mem.eql(u8, control.tab, name)) try out.append(session.gpa, i);
    }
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
    return tabNamed(session, control.tab);
}
