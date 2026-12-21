//! The undo history of a form: the states it has been in, the one it is
//! in now, and the one its file holds. A state's strings belong to the
//! session, which keeps every string until it ends; its controls belong
//! to the history.

const std = @import("std");

const Form = @import("../form/Form.zig");

const History = @This();

/// Oldest first; there is always at least one
states: std.ArrayList(State) = .empty,
/// The index of the state the form is in
now: usize = 0,
/// The index of the state its file holds; null when none does
saved: ?usize = 0,

pub const State = struct {
    form: Form,
    /// The selection on reaching this state, and in the state before it just before
    selected: ?usize,
    selected_before: ?usize,
};

/// Where an undo or a redo goes: the form and what to select in it
pub const Target = struct { form: *const Form, selected: ?usize };

/// A history whose one state is `form`, held as its file holds it
pub fn init(gpa: std.mem.Allocator, form: *const Form, selected: ?usize) error{OutOfMemory}!History {
    var history: History = .{};
    errdefer history.deinit(gpa);
    try history.states.append(gpa, try copy(gpa, form, selected, null));
    return history;
}

pub fn deinit(history: *History, gpa: std.mem.Allocator) void {
    for (history.states.items) |*state| gpa.free(state.form.controls);
    history.states.deinit(gpa);
}

/// The state the form is in
pub fn current(history: *const History) *const State {
    return &history.states.items[history.now];
}

/// Makes `form` the state after the current one, dropping the states that
/// were undone. `before` is what was selected before the change, `after` after it.
pub fn record(history: *History, gpa: std.mem.Allocator, form: *const Form, before: ?usize, after: ?usize) error{OutOfMemory}!void {
    const state = try copy(gpa, form, after, before);
    errdefer gpa.free(state.form.controls);
    try history.states.ensureUnusedCapacity(gpa, 1);
    for (history.states.items[history.now + 1 ..]) |*dropped| gpa.free(dropped.form.controls);
    history.states.shrinkRetainingCapacity(history.now + 1);
    if (history.saved) |saved| {
        if (saved > history.now) history.saved = null;
    }
    history.states.appendAssumeCapacity(state);
    history.now += 1;
}

pub fn canUndo(history: *const History) bool {
    return history.now > 0;
}

pub fn canRedo(history: *const History) bool {
    return history.now + 1 < history.states.items.len;
}

/// Steps back one state, or returns null at the first
pub fn undo(history: *History) ?Target {
    if (!history.canUndo()) return null;
    const left = &history.states.items[history.now];
    history.now -= 1;
    return .{ .form = &history.states.items[history.now].form, .selected = left.selected_before };
}

/// Steps forward one state, or returns null at the last
pub fn redo(history: *History) ?Target {
    if (!history.canRedo()) return null;
    history.now += 1;
    const state = &history.states.items[history.now];
    return .{ .form = &state.form, .selected = state.selected };
}

/// Notes that the file now holds the current state
pub fn markSaved(history: *History) void {
    history.saved = history.now;
}

/// Whether the current state differs from the one in the file
pub fn dirty(history: *const History) bool {
    const saved = history.saved orelse return true;
    return saved != history.now;
}

fn copy(gpa: std.mem.Allocator, form: *const Form, selected: ?usize, selected_before: ?usize) error{OutOfMemory}!State {
    var state: State = .{ .form = form.*, .selected = selected, .selected_before = selected_before };
    state.form.controls = try gpa.dupe(Form.Control, form.controls);
    return state;
}
