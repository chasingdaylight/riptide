//! A form being edited: its controls, which of them are selected, and the
//! history of its changes, which undoes them and says whether it has any
//! that are not saved. The window shows it and calls it; nothing here
//! knows of a window.

const std = @import("std");

const Form = @import("../form/Form.zig");
const History = @import("History.zig");
const Selection = @import("Selection.zig");
const adding = @import("session/adding.zig");
const arranging = @import("session/arranging.zig");
const geometry = @import("geometry.zig");
const kinds = @import("../form/kinds.zig");
const menu_editing = @import("menu_editing.zig");
const ordering = @import("session/ordering.zig");
const pages = @import("session/pages.zig");
const properties = @import("session/properties.zig");

const Session = @This();

gpa: std.mem.Allocator,
/// Holds every string of the form; it grows until the session ends
arena: std.heap.ArenaAllocator,
form: Form,
controls: std.ArrayList(Form.Control) = .empty,
selection: Selection = .{},
history: History = .{},
/// How many steps are open (`begin`); their changes are recorded when the outermost closes
open: u32 = 0,
/// What was selected before the change being made: taken when the
/// outermost step opens, or when a change made outside a step begins
before: std.ArrayList(usize) = .empty,
/// The ID of the next control or menu item added
next_id: u32 = 0,
/// C: the names besides one another's that the form's controls and handlers
/// may not have, once its files are known (`Form.cClash`); null for Zig
c_names: ?Form.CNames = null,
/// The page shown of each tab control, by its ID, counted from 1; the first when it has none
shown_pages: std.AutoHashMapUnmanaged(u32, u16) = .empty,

pub const Hit = struct { index: usize, part: geometry.Part };

/// What a name is given to
pub const NameUse = enum { control, function };

pub const NameError = error{ BadName, DuplicateName, Clash, OutOfMemory };
pub const HandlerError = error{ BadName, NoSuchEvent, Clash, Mismatch, OutOfMemory };

/// Why a function cannot handle an event: it already handles one whose
/// handlers take or give other things
pub const mismatch_message = "\"{s}\" already handles an event whose handler takes or gives other things.";

// what the session does, by concern, in files of their own
pub const add = adding.add;
pub const selected = adding.selected;
pub const paste = adding.paste;
pub const duplicateSelected = adding.duplicateSelected;
pub const tabOrder = ordering.tabOrder;
pub const setTabOrder = ordering.setTabOrder;
pub const place = arranging.place;
pub const removeSelected = arranging.removeSelected;
pub const moveSelected = arranging.moveSelected;
pub const restack = ordering.restack;
pub const reorder = ordering.reorder;
pub const canAlign = arranging.canAlign;
pub const canSpace = arranging.canSpace;
pub const alignSelected = arranging.alignSelected;
pub const spaceSelected = arranging.spaceSelected;
pub const rename = properties.rename;
pub const setText = properties.setText;
pub const resizeForm = properties.resizeForm;
pub const setMinSize = properties.setMinSize;
pub const setIcon = properties.setIcon;
pub const setImage = properties.setImage;
pub const handler = properties.handler;
pub const setHandler = properties.setHandler;
pub const formHandler = properties.formHandler;
pub const setFormHandler = properties.setFormHandler;
pub const setFlag = properties.setFlag;
pub const setAlignment = properties.setAlignment;
pub const setAnchor = properties.setAnchor;
pub const setDock = properties.setDock;
pub const setRange = properties.setRange;
pub const shownPage = pages.shownPage;
pub const showPage = pages.showPage;
pub const shown = pages.shown;
pub const setPages = pages.setPages;
pub const tabOf = pages.tabOf;
pub const stacking = pages.stacking;

/// A session on a copy of `form`, which is taken as its file holds it. Its
/// controls and menu items keep their IDs, which a new one's never repeat.
pub fn init(gpa: std.mem.Allocator, form: *const Form) error{OutOfMemory}!Session {
    var session: Session = .{ .gpa = gpa, .arena = .init(gpa), .form = form.* };
    errdefer session.deinit();
    const arena = session.arena.allocator();
    session.form.title = try arena.dupe(u8, form.title);
    session.form.icon = try arena.dupe(u8, form.icon);
    session.form.prefix = try arena.dupe(u8, form.prefix);
    for (&session.form.handlers.values) |*function| function.* = try arena.dupe(u8, function.*);
    session.form.controls = &.{};
    if (form.tab_order) |ids| session.form.tab_order = try arena.dupe(u32, ids);
    session.form.menu = try menu_editing.copy(arena, form.menu);
    for (form.menu) |item| session.next_id = @max(session.next_id, item.id + 1);
    for (form.controls) |control| {
        var copy = control;
        copy.name = try arena.dupe(u8, control.name);
        copy.text = try arena.dupe(u8, control.text);
        copy.tab = try arena.dupe(u8, control.tab);
        copy.pages = try dupeAll(arena, control.pages);
        for (&copy.handlers.values) |*function| function.* = try arena.dupe(u8, function.*);
        try session.controls.append(arena, copy);
        session.next_id = @max(session.next_id, control.id + 1);
    }
    arranging.keepPlaced(&session);
    session.history = try .init(gpa, &session.current());
    return session;
}

/// Copies of `strings` and of the list, in `arena`
pub fn dupeAll(arena: std.mem.Allocator, strings: []const []const u8) error{OutOfMemory}![]const []const u8 {
    const copy = try arena.alloc([]const u8, strings.len);
    for (strings, copy) |s, *c| c.* = try arena.dupe(u8, s);
    return copy;
}

pub fn deinit(session: *Session) void {
    session.shown_pages.deinit(session.gpa);
    session.before.deinit(session.gpa);
    session.selection.deinit(session.gpa);
    session.history.deinit(session.gpa);
    session.arena.deinit();
}

/// Whether the form differs from its file
pub fn dirty(session: *const Session) bool {
    return session.history.dirty() or !session.recorded();
}

/// Notes that the form was written to its file
pub fn markSaved(session: *Session) void {
    session.history.markSaved();
}

/// Opens a step: the changes made until the matching `end` are undone as
/// one (a drag, the fields of the properties applied together). Steps nest.
pub fn begin(session: *Session) error{OutOfMemory}!void {
    try session.mark();
    session.open += 1;
}

/// Closes the step `begin` opened, recording its changes when it is the
/// outermost. Panics when no step is open, which is a bug of the caller.
pub fn end(session: *Session) error{OutOfMemory}!void {
    if (session.open == 0) @panic("Session.end without begin");
    session.open -= 1;
    try session.commit();
}

pub fn canUndo(session: *const Session) bool {
    return session.open == 0 and session.history.canUndo();
}

pub fn canRedo(session: *const Session) bool {
    return session.open == 0 and session.history.canRedo();
}

/// Takes the form back to before its last change. Returns false when
/// there is none, or while a step is open.
pub fn undo(session: *Session) error{OutOfMemory}!bool {
    if (session.open > 0) return false;
    const target = session.history.undo() orelse return false;
    session.restore(target) catch |err| {
        _ = session.history.redo();
        return err;
    };
    return true;
}

/// Makes again the change last undone. Returns false when there is none,
/// or while a step is open.
pub fn redo(session: *Session) error{OutOfMemory}!bool {
    if (session.open > 0) return false;
    const target = session.history.redo() orelse return false;
    session.restore(target) catch |err| {
        _ = session.history.undo();
        return err;
    };
    return true;
}

fn restore(session: *Session, target: History.Target) error{OutOfMemory}!void {
    try session.controls.ensureTotalCapacity(session.arena.allocator(), target.form.controls.len);
    try session.selection.items.ensureTotalCapacity(session.gpa, target.selection.len);
    session.form = target.form.*;
    session.form.controls = &.{};
    session.controls.clearRetainingCapacity();
    session.controls.appendSliceAssumeCapacity(target.form.controls);
    session.selection.clear();
    session.selection.items.appendSliceAssumeCapacity(target.selection);
    session.selection.limit(session.controls.items.len);
}

/// Notes what is selected before a change, unless a step is open, whose
/// start says it
pub fn mark(session: *Session) error{OutOfMemory}!void {
    if (session.open > 0) return;
    session.before.clearRetainingCapacity();
    try session.before.appendSlice(session.gpa, session.selection.items.items);
}

/// Records the form as a step, unless a step is open or nothing changed
pub fn commit(session: *Session) error{OutOfMemory}!void {
    arranging.keepPlaced(session);
    if (session.open > 0 or session.recorded()) return;
    const form = session.current();
    try session.history.record(session.gpa, &form, session.before.items, session.selection.items.items);
}

/// Gives the form the menu `items`, whose strings are the session's (made
/// in its arena), as one change
pub fn setMenu(session: *Session, items: []const Form.menus.Item) error{OutOfMemory}!void {
    try session.mark();
    session.form.menu = items;
    try session.commit();
}

/// Records a change that left the selection as it was
pub fn commitKept(session: *Session) error{OutOfMemory}!void {
    try session.mark();
    try session.commit();
}

/// Whether the form is as the history's current state has it. Strings
/// are compared by address: a change always makes a new one.
fn recorded(session: *const Session) bool {
    var then = session.history.current().form;
    const now = session.form;
    if (then.controls.len != session.controls.items.len) return false;
    for (then.controls, session.controls.items) |a, b| {
        if (!std.meta.eql(a, b)) return false;
    }
    then.controls = now.controls;
    return std.meta.eql(then, now);
}

/// The form as it is now; valid until the next change
/// What else `name` would be in C, given to a control or to a function;
/// null for a Zig form
pub fn cClashOf(session: *const Session, name: []const u8, as: NameUse) ?Form.ClashWith {
    const names = session.c_names orelse return null;
    const form = session.current();
    return switch (as) {
        .control => form.cClashOf(names, name, .control),
        .function => form.cClashOf(names, name, .function),
    };
}

/// Whether `function` already handles an event whose handlers take or give
/// other things than `signature`
pub fn mismatched(session: *const Session, function: []const u8, signature: kinds.Signature) bool {
    const form = session.current();
    const now = form.signatureOf(function) orelse return false;
    return now != signature;
}

pub fn current(session: *const Session) Form {
    var form = session.form;
    form.controls = session.controls.items;
    return form;
}

pub fn rect(control: *const Form.Control) geometry.Rect {
    return .{ .x = control.x, .y = control.y, .width = control.width, .height = control.height };
}

/// What is at a point of the form: a handle of a selected control (the
/// primary's first), or else the topmost control there
pub fn hit(session: *const Session, x: i32, y: i32) ?Hit {
    const picked = session.selection.items.items;
    var k = picked.len;
    while (k > 0) {
        k -= 1;
        const r = rect(&session.controls.items[picked[k]]);
        for (geometry.handles) |part| {
            if (geometry.handleRect(r, part).contains(x, y)) return .{ .index = picked[k], .part = part };
        }
    }
    const controls = session.controls.items;
    var topmost: ?usize = null;
    for (controls, 0..) |*control, i| {
        if (!session.shown(i) or !rect(control).contains(x, y)) continue;
        if (topmost) |t| if (!Form.pages.over(controls, i, t)) continue;
        topmost = i;
    }
    return if (topmost) |i| .{ .index = i, .part = .body } else null;
}

/// The control the properties show and alignment follows: the one picked last
pub fn primary(session: *const Session) ?usize {
    return session.selection.primary();
}

/// What a click on the control at `index` does to the selection (see
/// `Selection.click`). Returns whether the control is selected after.
pub fn click(session: *Session, index: usize, toggled: bool) error{OutOfMemory}!bool {
    return session.selection.click(session.gpa, index, toggled);
}

pub fn selectNone(session: *Session) void {
    session.selection.clear();
}

/// Selects every control; the last on the form is the primary
pub fn selectAll(session: *Session) error{OutOfMemory}!void {
    const len = session.controls.items.len;
    try session.selection.items.ensureTotalCapacity(session.gpa, len);
    session.selection.clear();
    for (0..len) |i| if (session.shown(i)) session.selection.items.appendAssumeCapacity(i);
}

/// Selects the controls that `band` touches, in their order on the form,
/// so that the topmost is the primary. With `keep`, those selected stay.
pub fn selectTouching(session: *Session, band: geometry.Rect, keep: bool) error{OutOfMemory}!void {
    if (!keep) session.selection.clear();
    for (session.controls.items, 0..) |*control, i| {
        if (band.touches(rect(control)) and session.shown(i) and !session.selection.contains(i)) try session.selection.pick(session.gpa, i);
    }
}
