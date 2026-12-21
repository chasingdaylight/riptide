//! The order of a form's controls, which is the order of its rows: the
//! drawing order (each drawn over those before it) and the tab order. A
//! new order is given as the old indices in their new places.

const std = @import("std");

const Form = @import("../form/Form.zig");
const geometry = @import("geometry.zig");

/// Where the selected controls go in the drawing order, keeping their own order
pub const Move = enum {
    /// Last, over every other control
    front,
    /// First, under every other control
    back,
    /// One place later, over the next control
    forward,
    /// One place earlier, under the control before
    backward,
};

/// The order of `len` controls once those at `picked` move as `how` says;
/// allocated with `gpa`
pub fn moved(gpa: std.mem.Allocator, len: usize, picked: []const usize, how: Move) error{OutOfMemory}![]usize {
    const order = try gpa.alloc(usize, len);
    errdefer gpa.free(order);
    const is_picked = try gpa.alloc(bool, len);
    defer gpa.free(is_picked);
    @memset(is_picked, false);
    for (picked) |i| is_picked[i] = true;
    for (order, 0..) |*o, i| o.* = i;
    switch (how) {
        .front, .back => {
            var n: usize = 0;
            // the others, then the picked, or the other way round
            for ([_]bool{ how == .front, how == .back }) |take_picked| {
                for (0..len) |i| {
                    if (is_picked[i] == take_picked) continue;
                    order[n] = i;
                    n += 1;
                }
            }
        },
        // each picked control trades places with the unpicked one beside it
        .forward => {
            var k = len;
            while (k > 1) {
                k -= 1;
                if (is_picked[order[k - 1]] and !is_picked[order[k]]) std.mem.swap(usize, &order[k - 1], &order[k]);
            }
        },
        .backward => {
            for (1..len) |k| {
                if (is_picked[order[k]] and !is_picked[order[k - 1]]) std.mem.swap(usize, &order[k - 1], &order[k]);
            }
        },
    }
    return order;
}

/// The order of `len` controls once the one at `index` takes the next number
/// of a renumbering in which the first `next` places are numbered already:
/// it moves to place `next`, or to the end of the numbered ones when it is
/// one of them. Allocated with `gpa`.
pub fn numbered(gpa: std.mem.Allocator, len: usize, index: usize, next: usize) error{OutOfMemory}![]usize {
    const order = try gpa.alloc(usize, len);
    for (order, 0..) |*o, i| o.* = i;
    const to = if (index < next) next - 1 else @min(next, len - 1);
    const from = index;
    if (from < to) {
        @memmove(order[from..to], order[from + 1 .. to + 1]);
    } else if (from > to) {
        @memmove(order[to + 1 .. from + 1], order[to..from]);
    }
    order[to] = from;
    return order;
}

/// The size of the box that shows a control's number in tab-order mode:
/// the room around the digits, each digit's width, and its height, in form pixels
const number_room = 6;
const number_digit = 7;
const number_height = 16;

/// The box that shows a control's number (from 1) in tab-order mode, at
/// its top left corner, in form pixels
pub fn numberBox(control: *const Form.Control, number: usize) geometry.Rect {
    var digits: i32 = 1;
    var rest = number / 10;
    while (rest > 0) : (rest /= 10) digits += 1;
    return .{ .x = control.x, .y = control.y, .width = number_room + number_digit * digits, .height = number_height };
}

/// The control that a click at a point of the form renumbers in tab-order
/// mode: the one whose number is there, or else the topmost one there,
/// each searched from the last, which is drawn over the others
pub fn numberAt(controls: []const Form.Control, x: i32, y: i32) ?usize {
    var i = controls.len;
    while (i > 0) {
        i -= 1;
        if (numberBox(&controls[i], i + 1).contains(x, y)) return i;
    }
    i = controls.len;
    while (i > 0) {
        i -= 1;
        const c = &controls[i];
        const r: geometry.Rect = .{ .x = c.x, .y = c.y, .width = c.width, .height = c.height };
        if (r.contains(x, y)) return i;
    }
    return null;
}

/// How many places are numbered once the control at `index` took the next
/// number (see `numbered`); none again once all of them are
pub fn nextAfter(len: usize, index: usize, next: usize) usize {
    const after = if (index < next) next else next + 1;
    return if (after >= len) 0 else after;
}
