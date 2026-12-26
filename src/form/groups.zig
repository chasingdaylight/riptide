//! The groups of a form's controls: of its radio buttons, one checked in
//! each, and of the arrow keys. A group is what lies in one container, as in
//! Windows Forms: a group box, a page of a tab control, or the form. The
//! standard files do the same in each language.

const std = @import("std");

const Form = @import("Form.zig");

const Control = Form.Control;

/// The index of the container the control at `index` lies in: the innermost
/// group box, else the tab control whose page it is on; null for the form.
/// Going from a container to its own always ends at the form.
pub fn container(controls: []const Control, index: usize) ?usize {
    return boxOf(controls, index) orelse Form.pages.tabOf(controls, index);
}

/// The index of the first control of the group the control at `index` is in
pub fn of(controls: []const Control, index: usize) usize {
    const box = boxOf(controls, index);
    for (controls[0..index], 0..) |*control, i| {
        if (samePage(control, &controls[index]) and boxOf(controls, i) == box) return i;
    }
    return index;
}

// the index of the innermost group box the control at `index` lies in: the
// smallest on the same page, or on none as it, that its top left corner is
// in, the last of those of one size; null for none. A group box lies only in
// a larger one, so that no two lie in each other, and a status bar in none.
fn boxOf(controls: []const Control, index: usize) ?usize {
    const control = &controls[index];
    if (control.kind.info().bottom) return null;
    var found: ?usize = null;
    var smallest: i64 = std.math.maxInt(i64);
    for (controls, 0..) |*box, i| {
        if (box.kind != .groupbox or i == index or !samePage(box, control)) continue;
        const right = @as(i32, box.x) + box.width;
        const bottom = @as(i32, box.y) + box.height;
        if (control.x < box.x or control.y < box.y or control.x >= right or control.y >= bottom) continue;
        const area = @as(i64, box.width) * box.height;
        if (control.kind == .groupbox and area <= @as(i64, control.width) * control.height) continue;
        if (area > smallest) continue;
        smallest = area;
        found = i;
    }
    return found;
}

/// Whether the two are on one page of one tab control, or both on none
pub fn samePage(a: *const Control, b: *const Control) bool {
    return a.page == b.page and (a.page == 0 or std.mem.eql(u8, a.tab, b.tab));
}
