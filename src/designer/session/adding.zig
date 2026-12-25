//! Adding controls to the session's form: one of a kind from the toolbox,
//! or copies of others, pasted or duplicated

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const arranging = @import("arranging.zig");
const clear_place = @import("clear_place.zig");
const geometry = @import("../geometry.zig");
const groups = @import("../../form/groups.zig");
const kinds = @import("../../form/kinds.zig");
const ordering = @import("ordering.zig");
const pages = @import("pages.zig");

/// Adds a control of `kind` with its top left corner near the point, names
/// it after its kind (after the form's prefix, in capitals, when it has
/// one), selects it and returns its index
pub fn add(session: *Session, kind: kinds.Kind, x: i32, y: i32) error{OutOfMemory}!usize {
    try session.mark();
    const arena = session.arena.allocator();
    const info = kind.info();
    const text, const name = try freeName(session, kind);
    try session.controls.append(arena, .{
        .id = session.next_id,
        .kind = kind,
        .name = name,
        .text = if (info.caption) text else "",
        .x = std.math.lossyCast(i16, geometry.snap(x)),
        .y = std.math.lossyCast(i16, geometry.snap(y)),
        .width = info.width,
        .height = info.height,
    });
    session.next_id += 1;
    const index = session.controls.items.len - 1;
    pages.follow(session, index);
    try session.selection.only(session.gpa, index);
    try ordering.keepTabOrder(session);
    try session.commit();
    return index;
}

/// The first name free on the form of `kind` and a number (`button3`, or
/// `HELLO_BUTTON3` with a prefix), and that word as a new control's text
pub fn freeName(session: *Session, kind: kinds.Kind) error{OutOfMemory}!struct { []const u8, []const u8 } {
    const a = session.arena.allocator();
    const prefix = session.form.prefix;
    var n: usize = 1;
    while (true) : (n += 1) {
        const text = try a.print("{t}{d}", .{ kind, n });
        const name = if (prefix.len == 0) text else try std.ascii.allocUpperString(a, try a.print("{s}{s}", .{ prefix, text }));
        if (session.current().find(name) == null) return .{ text, name };
    }
}

/// The selected controls and what goes along with them (`arranging.taken`),
/// in their order on the form, allocated with `gpa`; their strings are the session's
pub fn selected(session: *const Session, gpa: std.mem.Allocator, contents: Session.Contents) error{OutOfMemory}![]Form.Control {
    const indices = try session.taken(session.gpa, contents);
    defer session.gpa.free(indices);
    const copies = try gpa.alloc(Form.Control, indices.len);
    for (indices, copies) |i, *copy| copy.* = session.controls.items[i];
    return copies;
}

/// Adds copies of `controls` after the others, as one step, and selects
/// those that lie in no other of them. Each keeps its name when no control of the form
/// has it and it begins with the form's prefix, and else gets a free one as a new control
/// does. Where they would lie on what is there, a group box or a tab control goes clear of it, with
/// the rest (`clear_place`). Without one, or without room for it, they move together down and right by
/// two steps of the grid while one would lie where a control already is, or a group box copied with
/// its controls would mix them with others (`mixed`), as far as the form goes for the latter.
pub fn paste(session: *Session, controls: []const Form.Control) error{OutOfMemory}!void {
    if (controls.len == 0) return;
    try session.mark();
    const arena = session.arena.allocator();
    const step = 2 * geometry.grid;
    const had = session.controls.items.len;
    var offset: i32 = 0;
    // each round moves past at least one control in the way
    for (0..had + 1) |_| {
        if (!covers(session.controls.items, controls, offset)) break;
        offset += step;
    }
    try session.controls.ensureUnusedCapacity(arena, controls.len);
    try session.selection.items.ensureTotalCapacity(session.gpa, controls.len);
    session.selection.clear();
    for (controls) |control| {
        var copy = control;
        copy.id = session.next_id;
        const keep = Form.isName(control.name) and std.mem.startsWith(u8, control.name, session.form.prefix) and session.current().find(control.name) == null;
        copy.name = if (keep)
            try arena.dupe(u8, control.name)
        else
            (try freeName(session, control.kind))[1];
        copy.text = try arena.dupe(u8, control.text);
        copy.image = try arena.dupe(u8, control.image);
        copy.pages = try Session.dupeAll(arena, control.pages);
        for (&copy.handlers.values) |*function| function.* = try arena.dupe(u8, function.*);
        session.controls.appendAssumeCapacity(copy);
        session.next_id += 1;
        session.selection.items.appendAssumeCapacity(session.controls.items.len - 1);
    }
    // a copy on a page of a tab control copied with it is on that page of the copy
    const copies = session.controls.items[had..];
    for (copies, 0..) |*copy, i| {
        if (Form.pages.tabOf(controls, i)) |tab| copy.tab = copies[tab].name;
    }
    // for each control, the copy that takes it along
    const holders = try session.gpa.alloc(?usize, had + copies.len);
    defer session.gpa.free(holders);
    @memset(holders, null);
    for (holders[had..], 0..) |*holder, i| {
        if (groups.container(controls, i)) |at| holder.* = had + at;
    }
    const fresh = try session.gpa.dupe(Form.Control, copies);
    defer session.gpa.free(fresh);
    if (!goClear(session, fresh, holders, offset != 0)) {
        putCopies(session, fresh, holders, .{ .x = offset, .y = offset });
        var at = offset;
        while (mixed(session.controls.items, had, holders) or covers(session.controls.items[0..had], controls, at)) {
            at += step;
            const on_form = onForm(&session.form, controls, holders[had..], at);
            const by = if (on_form) at else offset;
            putCopies(session, fresh, holders, .{ .x = by, .y = by });
            if (!on_form) break;
        }
    }
    // those that go along are not selected themselves: they would be aligned for themselves
    session.selection.clear();
    for (holders[had..], had..) |holder, i| {
        if (holder == null) session.selection.items.appendAssumeCapacity(i);
    }
    try ordering.keepTabOrder(session);
    try session.commit();
}

// puts the copies clear of what is there, when a container among them would lie on it (`covered`: one's
// corner is on another's) and there is such a place; returns whether they are placed
fn goClear(session: *Session, fresh: []const Form.Control, holders: []const ?usize, covered: bool) bool {
    const controls = session.controls.items;
    const had = controls.len - fresh.len;
    if (!clear_place.wanted(controls, had, holders)) return false;
    putCopies(session, fresh, holders, .{});
    if (!covered and !mixed(controls, had, holders) and !clear_place.onOriginal(controls, had, holders)) return true;
    const by = clear_place.find(session, had, holders) orelse return false;
    putCopies(session, fresh, holders, by);
    return true;
}

// whether one of `controls`, moved by `offset` both ways, has its corner
// where one of `there` has its own
fn covers(there: []const Form.Control, controls: []const Form.Control, offset: i32) bool {
    for (controls) |c| {
        for (there) |o| {
            if (@as(i32, c.x) + offset == o.x and @as(i32, c.y) + offset == o.y) return true;
        }
    }
    return false;
}

// whether a group box copied with its controls holds one of the first `had`
// controls, those that were there, or one of its own lies in another box
fn mixed(controls: []const Form.Control, had: usize, holders: []const ?usize) bool {
    for (controls, holders, 0..) |_, holder, i| {
        const in = groups.container(controls, i);
        if (holder) |to| {
            if (in != to) return true;
        } else if (i < had) if (in) |box| if (box >= had and std.mem.findScalar(?usize, holders, box) != null) return true;
    }
    return false;
}

// whether each of `controls` that none takes along has its corner on the form, moved by `offset` both ways
fn onForm(form: *const Form, controls: []const Form.Control, holders: []const ?usize, offset: i32) bool {
    for (controls, holders) |*c, holder| {
        if (holder == null and (c.x + offset >= form.width or c.y + offset >= form.height)) return false;
    }
    return true;
}

// puts the copies, the last controls, `offset` from where `fresh` has them.
// Docking puts a copy at an edge of the room left, whatever the offset: those
// that lie in it keep their places in it, where there was room for it.
fn putCopies(session: *Session, fresh: []const Form.Control, holders: []const ?usize, offset: clear_place.Offset) void {
    const controls = session.controls.items;
    const had = controls.len - fresh.len;
    for (controls[had..], fresh) |*copy, *from| {
        copy.* = from.*;
        copy.x = std.math.lossyCast(i16, from.x + offset.x);
        copy.y = std.math.lossyCast(i16, from.y + offset.y);
    }
    arranging.keepPlaced(session);
    for (controls[had..], had..) |*copy, i| {
        if (copy.dock != .none) continue;
        var at = holders[i];
        while (at) |k| : (at = holders[k]) if (controls[k].dock != .none) break;
        const k = at orelse continue;
        const box = &controls[k];
        if (box.width == 0 or box.height == 0) continue;
        const was = &fresh[k - had];
        copy.x = std.math.lossyCast(i16, copy.x + box.x - was.x - offset.x);
        copy.y = std.math.lossyCast(i16, copy.y + box.y - was.y - offset.y);
    }
    arranging.settle(session, session.selection.items.items, holders);
}

/// Pastes copies of the selected controls beside them, with what lies in
/// them, as one step
pub fn duplicateSelected(session: *Session) error{OutOfMemory}!void {
    const picked = try session.selected(session.gpa, .with);
    defer session.gpa.free(picked);
    try session.paste(picked);
}
