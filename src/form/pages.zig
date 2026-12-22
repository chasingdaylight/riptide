//! The pages of a form's tab controls, which may hold tab controls of their
//! own: which tab control a control is on a page of, at any depth, and the
//! order the controls stack in, each tab control under the controls on its
//! pages. The standard files do the same in each language.

const std = @import("std");

const Form = @import("Form.zig");

const Control = Form.Control;
const Allocator = std.mem.Allocator;

/// Which row is stacked on top where controls overlap, tab controls aside
pub const Top = enum { first, last };

/// The index of the tab control whose page the control at `index` is on, if
/// it is on one of a tab control's
pub fn tabOf(controls: []const Control, index: usize) ?usize {
    const control = &controls[index];
    if (control.page == 0) return null;
    for (controls, 0..) |*tab, i| {
        if (tab.kind == .tabs and std.mem.eql(u8, tab.name, control.tab)) return i;
    }
    return null;
}

/// Whether the control at `index` is on a page of the tab control at `tab`,
/// or on a page of a tab control that is, and so on
pub fn within(controls: []const Control, index: usize, tab: usize) bool {
    var at = index;
    // a loop of pages, which `Form.problem` refuses, ends the walk
    for (controls) |_| {
        at = tabOf(controls, at) orelse return false;
        if (at == tab) return true;
    }
    return false;
}

/// Whether the tab control at `index` is on a page of itself, or of a tab
/// control on its pages
pub fn looped(controls: []const Control, index: usize) bool {
    return within(controls, index, index);
}

/// Whether the control at `a` is stacked over the one at `b`: by their rows
/// as `top` says, but each tab control just under the lowest of the controls
/// on its pages that would be under it, as the standard files stack them
pub fn over(controls: []const Control, top: Top, a: usize, b: usize) bool {
    const ka = key(controls, top, a);
    const kb = key(controls, top, b);
    if (ka != kb) return if (top == .last) ka > kb else ka < kb;
    // a tab control and the control it went just under: the deeper is over
    return depth(controls, a) > depth(controls, b);
}

/// The indices of `controls` from the topmost down (see `over`)
pub fn stack(gpa: Allocator, controls: []const Control, top: Top) Allocator.Error![]usize {
    const order = try gpa.alloc(usize, controls.len);
    errdefer gpa.free(order);
    const keys = try gpa.alloc([2]usize, controls.len);
    defer gpa.free(keys);
    for (order, keys, 0..) |*o, *k, i| {
        o.* = i;
        k.* = .{ key(controls, top, i), depth(controls, i) };
    }
    const Context = struct {
        keys: []const [2]usize,
        top: Top,
        fn lessThan(c: @This(), a: usize, b: usize) bool {
            const ka = c.keys[a];
            const kb = c.keys[b];
            if (ka[0] != kb[0]) return if (c.top == .last) ka[0] > kb[0] else ka[0] < kb[0];
            return ka[1] > kb[1];
        }
    };
    std.mem.sort(usize, order, Context{ .keys = keys, .top = top }, Context.lessThan);
    return order;
}

// the row a control stacks by: its own, or a tab control's lowest of its
// own and those of the controls on its pages
fn key(controls: []const Control, top: Top, index: usize) usize {
    var k = index;
    if (controls[index].kind != .tabs) return k;
    for (0..controls.len) |i| {
        if (within(controls, i, index)) k = if (top == .last) @min(k, i) else @max(k, i);
    }
    return k;
}

// how many tab controls' pages the control is on, one within another
fn depth(controls: []const Control, index: usize) usize {
    var n: usize = 0;
    var at = index;
    for (controls) |_| {
        at = tabOf(controls, at) orelse break;
        n += 1;
    }
    return n;
}
