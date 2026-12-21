//! The undo history of a form: the states it has been in, the one it is
//! in now, and the one its file holds. A state's strings belong to the
//! session, which keeps every string until it ends; its controls and
//! selections belong to the history.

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
    /// The selection on reaching this state, and in the state before it
    /// just before; indices of controls, the primary last
    selection: []const usize,
    selection_before: []const usize,
};

/// Where an undo or a redo goes: the form and what to select in it
pub const Target = struct { form: *const Form, selection: []const usize };

/// A history whose one state is `form`, held as its file holds it, with nothing selected
pub fn init(gpa: std.mem.Allocator, form: *const Form) error{OutOfMemory}!History {
    var history: History = .{};
    errdefer history.deinit(gpa);
    try history.states.ensureUnusedCapacity(gpa, 1);
    history.states.appendAssumeCapacity(try copy(gpa, form, &.{}, &.{}));
    return history;
}

pub fn deinit(history: *History, gpa: std.mem.Allocator) void {
    for (history.states.items) |*state| free(gpa, state);
    history.states.deinit(gpa);
}

/// The state the form is in
pub fn current(history: *const History) *const State {
    return &history.states.items[history.now];
}

/// Makes `form` the state after the current one, dropping the states that
/// were undone. `before` is what was selected before the change, `after` after it.
pub fn record(history: *History, gpa: std.mem.Allocator, form: *const Form, before: []const usize, after: []const usize) error{OutOfMemory}!void {
    var state = try copy(gpa, form, after, before);
    errdefer free(gpa, &state);
    try history.states.ensureUnusedCapacity(gpa, 1);
    for (history.states.items[history.now + 1 ..]) |*dropped| free(gpa, dropped);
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
    return .{ .form = &history.states.items[history.now].form, .selection = left.selection_before };
}

/// Steps forward one state, or returns null at the last
pub fn redo(history: *History) ?Target {
    if (!history.canRedo()) return null;
    history.now += 1;
    const state = &history.states.items[history.now];
    return .{ .form = &state.form, .selection = state.selection };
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

fn copy(gpa: std.mem.Allocator, form: *const Form, selection: []const usize, selection_before: []const usize) error{OutOfMemory}!State {
    const controls = try gpa.dupe(Form.Control, form.controls);
    errdefer gpa.free(controls);
    const after = try gpa.dupe(usize, selection);
    errdefer gpa.free(after);
    const before = try gpa.dupe(usize, selection_before);
    var state: State = .{ .form = form.*, .selection = after, .selection_before = before };
    state.form.controls = controls;
    return state;
}

fn free(gpa: std.mem.Allocator, state: *const State) void {
    gpa.free(state.form.controls);
    gpa.free(state.selection);
    gpa.free(state.selection_before);
}
