//! The groups of a form's controls: of its radio buttons, one checked in
//! each, and of the arrow keys. A group is what lies in one container, as in
//! Windows Forms: a group box, a page of a tab control, or the form. The
//! standard files do the same in each language.

const std = @import("std");

const Form = @import("Form.zig");

const Control = Form.Control;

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
// in, the last of those of one size; null for none
fn boxOf(controls: []const Control, index: usize) ?usize {
    const control = &controls[index];
    var found: ?usize = null;
    var smallest: i64 = std.math.maxInt(i64);
    for (controls, 0..) |*box, i| {
        if (box.kind != .groupbox or i == index or !samePage(box, control)) continue;
        const right = @as(i32, box.x) + box.width;
        const bottom = @as(i32, box.y) + box.height;
        if (control.x < box.x or control.y < box.y or control.x >= right or control.y >= bottom) continue;
        const area = @as(i64, box.width) * box.height;
        if (area > smallest) continue;
        smallest = area;
        found = i;
    }
    return found;
}

fn samePage(a: *const Control, b: *const Control) bool {
    return a.page == b.page and (a.page == 0 or std.mem.eql(u8, a.tab, b.tab));
}
