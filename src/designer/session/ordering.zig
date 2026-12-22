//! The order of the session's controls: the drawing order of the rows, and
//! the tab order

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const order = @import("../order.zig");

/// The tab order, the controls' IDs, allocated with `gpa`
pub fn tabOrder(session: *const Session, gpa: std.mem.Allocator) error{OutOfMemory}![]u32 {
    return order.tabIds(gpa, session.controls.items, session.form.tab_order);
}

/// Makes `ids`, each control's ID once, the tab order, as one step; a form
/// without one of its own gets one unless `ids` is the rows' order
pub fn setTabOrder(session: *Session, ids: []const u32) error{OutOfMemory}!void {
    const now = try session.tabOrder(session.gpa);
    defer session.gpa.free(now);
    if (std.mem.eql(u32, now, ids)) return;
    session.form.tab_order = try session.arena.allocator().dupe(u32, ids);
    try session.commitKept();
}

/// Keeps a tab order of the form's own in step with its controls after
/// some were added or removed; none is left when no control is
pub fn keepTabOrder(session: *Session) error{OutOfMemory}!void {
    const ids = session.form.tab_order orelse return;
    session.form.tab_order = if (session.controls.items.len == 0) null else try order.keptInStep(session.arena.allocator(), session.controls.items, ids);
}

/// Moves the selected controls in the drawing order (see `order.Move`), as
/// one step; the tab order stays as it was
pub fn restack(session: *Session, how: order.Move) error{OutOfMemory}!void {
    const new = try order.moved(session.gpa, session.controls.items.len, session.selection.items.items, how);
    defer session.gpa.free(new);
    // the rows' order was the tab order until now
    if (session.form.tab_order == null) {
        for (new, 0..) |from, to| {
            if (from != to) break;
        } else return;
        session.form.tab_order = try order.tabIds(session.arena.allocator(), session.controls.items, null);
    }
    try session.reorder(new);
}

/// Puts the controls in the order `new` gives, the old index of each in its
/// new place, as one step; the same controls stay selected. Panics when
/// `new` is not a permutation of the controls, which is a bug of the caller.
pub fn reorder(session: *Session, new: []const usize) error{OutOfMemory}!void {
    const items = session.controls.items;
    if (new.len != items.len) @panic("Session.reorder: wrong length");
    const old = try session.gpa.dupe(Form.Control, items);
    defer session.gpa.free(old);
    const went = try session.gpa.alloc(usize, items.len);
    defer session.gpa.free(went);
    try session.mark();
    for (new, items, 0..) |from, *slot, to| {
        slot.* = old[from];
        went[from] = to;
    }
    for (session.selection.items.items) |*i| i.* = went[i.*];
    try session.commit();
}
