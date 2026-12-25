//! Adding controls to the session's form: one of a kind from the toolbox,
//! or copies of others, pasted or duplicated

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const geometry = @import("../geometry.zig");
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

/// The selected controls, in their order on the form, allocated with
/// `gpa`; their strings are the session's
pub fn selected(session: *const Session, gpa: std.mem.Allocator) error{OutOfMemory}![]Form.Control {
    const picked = try gpa.dupe(usize, session.selection.items.items);
    defer gpa.free(picked);
    std.mem.sort(usize, picked, {}, std.sort.asc(usize));
    return session.copiesOf(gpa, picked);
}

/// The controls at `indices`, in their order, allocated with `gpa`; their
/// strings are the session's
pub fn copiesOf(session: *const Session, gpa: std.mem.Allocator, indices: []const usize) error{OutOfMemory}![]Form.Control {
    const copies = try gpa.alloc(Form.Control, indices.len);
    for (indices, copies) |i, *copy| copy.* = session.controls.items[i];
    return copies;
}

/// Adds copies of `controls` after the others, as one step, and selects
/// them. Each keeps its name when no control of the form has it and it begins
/// with the form's prefix, and else gets a free one as a new control does; together they move down and right
/// by two steps of the grid while one would lie where a control already is.
pub fn paste(session: *Session, controls: []const Form.Control) error{OutOfMemory}!void {
    if (controls.len == 0) return;
    try session.mark();
    const arena = session.arena.allocator();
    const step = 2 * geometry.grid;
    const had = session.controls.items.len;
    var offset: i32 = 0;
    // each round moves past at least one control in the way
    for (0..had + 1) |_| {
        if (!covers(session, controls, offset)) break;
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
        copy.pages = try Session.dupeAll(arena, control.pages);
        for (&copy.handlers.values) |*function| function.* = try arena.dupe(u8, function.*);
        copy.x = std.math.lossyCast(i16, @as(i32, control.x) + offset);
        copy.y = std.math.lossyCast(i16, @as(i32, control.y) + offset);
        session.controls.appendAssumeCapacity(copy);
        session.next_id += 1;
        session.selection.items.appendAssumeCapacity(session.controls.items.len - 1);
    }
    // a copy on a page of a tab control copied with it stays on that page
    // of the copy; the others go on the page they are put on, once the
    // first are where they stay
    const copies = session.controls.items[had..];
    const kept = try session.gpa.alloc(bool, copies.len);
    defer session.gpa.free(kept);
    for (copies, controls, kept) |*copy, control, *keep| {
        keep.* = false;
        for (controls, copies) |tab, tab_copy| {
            if (copy.page != 0 and tab.kind == .tabs and std.mem.eql(u8, control.tab, tab.name)) {
                copy.tab = tab_copy.name;
                keep.* = true;
                break;
            }
        }
    }
    for (kept, had..) |keep, i| if (!keep) pages.follow(session, i);
    try ordering.keepTabOrder(session);
    try session.commit();
}

/// Whether one of `controls`, moved by `offset` both ways, has its corner
/// where a control of the form has its own
pub fn covers(session: *const Session, controls: []const Form.Control, offset: i32) bool {
    for (controls) |c| {
        for (session.controls.items) |o| {
            if (@as(i32, c.x) + offset == o.x and @as(i32, c.y) + offset == o.y) return true;
        }
    }
    return false;
}

/// Pastes copies of the selected controls beside them, as one step
pub fn duplicateSelected(session: *Session) error{OutOfMemory}!void {
    const picked = try session.selected(session.gpa);
    defer session.gpa.free(picked);
    try session.paste(picked);
}
