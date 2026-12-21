//! The controls selected on a form, by index, in the order they were
//! picked. The last one picked is the primary: the properties show it, and
//! alignment follows its edges.

const std = @import("std");

const Selection = @This();

/// Each index once; the primary last
items: std.ArrayList(usize) = .empty,

pub fn deinit(selection: *Selection, gpa: std.mem.Allocator) void {
    selection.items.deinit(gpa);
}

pub fn count(selection: *const Selection) usize {
    return selection.items.items.len;
}

/// The control picked last, or null when none is selected
pub fn primary(selection: *const Selection) ?usize {
    const items = selection.items.items;
    return if (items.len == 0) null else items[items.len - 1];
}

pub fn contains(selection: *const Selection, index: usize) bool {
    return std.mem.findScalar(usize, selection.items.items, index) != null;
}

pub fn clear(selection: *Selection) void {
    selection.items.clearRetainingCapacity();
}

/// Selects `indices`, in their order, and nothing else
pub fn set(selection: *Selection, gpa: std.mem.Allocator, indices: []const usize) error{OutOfMemory}!void {
    try selection.items.ensureTotalCapacity(gpa, indices.len);
    selection.items.clearRetainingCapacity();
    for (indices) |index| {
        if (!selection.contains(index)) selection.items.appendAssumeCapacity(index);
    }
}

/// Selects the control at `index` alone
pub fn only(selection: *Selection, gpa: std.mem.Allocator, index: usize) error{OutOfMemory}!void {
    try selection.set(gpa, &.{index});
}

/// Adds the control at `index`, or makes it the primary when it is selected already
pub fn pick(selection: *Selection, gpa: std.mem.Allocator, index: usize) error{OutOfMemory}!void {
    try selection.items.ensureUnusedCapacity(gpa, 1);
    selection.drop(index);
    selection.items.appendAssumeCapacity(index);
}

/// Adds the control at `index`, or removes it when it is selected
pub fn toggle(selection: *Selection, gpa: std.mem.Allocator, index: usize) error{OutOfMemory}!void {
    if (selection.contains(index)) selection.drop(index) else try selection.pick(gpa, index);
}

/// What a click on the control at `index` does: with `toggle` (Shift or
/// Ctrl held) it adds or removes the control; otherwise it selects the
/// control alone, or makes it the primary when it is selected already, so
/// that a group can be taken hold of. Returns whether it is selected after.
pub fn click(selection: *Selection, gpa: std.mem.Allocator, index: usize, toggled: bool) error{OutOfMemory}!bool {
    if (toggled) {
        try selection.toggle(gpa, index);
    } else if (selection.contains(index)) {
        try selection.pick(gpa, index);
    } else try selection.only(gpa, index);
    return selection.contains(index);
}

/// Keeps only the indices below `len`, the number of controls
pub fn limit(selection: *Selection, len: usize) void {
    var kept: usize = 0;
    for (selection.items.items) |index| {
        if (index >= len) continue;
        selection.items.items[kept] = index;
        kept += 1;
    }
    selection.items.shrinkRetainingCapacity(kept);
}

fn drop(selection: *Selection, index: usize) void {
    const at = std.mem.findScalar(usize, selection.items.items, index) orelse return;
    _ = selection.items.orderedRemove(at);
}
