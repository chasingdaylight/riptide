//! Where a copy of a group box or a tab control goes clear of the one it was
//! copied from and of the other containers (#809)

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const geometry = @import("../geometry.zig");
const groups = @import("../../form/groups.zig");
const pages = @import("pages.zig");

const Control = Form.Control;
const Rect = geometry.Rect;

/// How far copies move at a time, and how far they stay from other controls
pub const step = 2 * geometry.grid;

// the height of a tab control's tabs, and of a group box's text, in which a copy is not put
const tabs_height = 24;
const text_height = 16;

/// How far copies move
pub const Offset = struct { x: i32 = 0, y: i32 = 0 };

/// Whether the copies, the controls from `had` on, hold a group box or a tab
/// control that docking does not place and that no other of them takes along
/// (`holders` says for each control which takes it, null for none)
pub fn wanted(controls: []const Control, had: usize, holders: []const ?usize) bool {
    for (controls[had..], holders[had..]) |*c, holder| {
        if (holder == null and c.dock == .none and isContainer(c)) return true;
    }
    return false;
}

/// Whether a copy of a container overlaps a control there of its kind and size, taken for the one
/// it was copied from
pub fn onOriginal(controls: []const Control, had: usize, holders: []const ?usize) bool {
    for (controls[had..], holders[had..]) |*c, holder| {
        if (holder != null or !isContainer(c)) continue;
        for (controls[0..had]) |*o| {
            if (o.kind != c.kind or o.width != c.width or o.height != c.height or !groups.samePage(o, c)) continue;
            if (overlap(Session.rect(o), Session.rect(c))) return true;
        }
    }
    return false;
}

/// How far the copies, the controls from `had` on, where they were copied
/// from, move together to be clear: right of it, or else below it, or else to
/// the nearest such place; in the container they lie in, or else in the one
/// around that, up to the form; clear of every control where there is room,
/// or else of the containers. Null when there is no such place.
pub fn find(session: *const Session, had: usize, holders: []const ?usize) ?Offset {
    const controls = session.controls.items;
    var area = home(controls, had, holders);
    while (true) {
        for ([_]Of{ .all, .containers }) |of| {
            for ([_]i32{ step, 0 }) |gap| {
                const search: Search = .{ .session = session, .had = had, .holders = holders, .area = area, .of = of, .gap = gap };
                if (search.run()) |by| return by;
            }
        }
        area = groups.container(controls, area orelse return null);
    }
}

// what a place is to be clear of
const Of = enum { all, containers };

const Search = struct {
    session: *const Session,
    had: usize,
    holders: []const ?usize,
    /// The container the place is in, null for the form
    area: ?usize,
    of: Of,
    gap: i32,

    fn run(s: *const Search) ?Offset {
        const room = s.offsets() orelse return null;
        if (room.y <= 0 and room.y + room.height >= 0) {
            var x: i32 = step;
            while (x <= room.x + room.width) : (x += step) if (s.free(.{ .x = x })) return .{ .x = x };
        }
        if (room.x <= 0 and room.x + room.width >= 0) {
            var y: i32 = step;
            while (y <= room.y + room.height) : (y += step) if (s.free(.{ .y = y })) return .{ .y = y };
        }
        var found: ?Offset = null;
        var nearest: i64 = std.math.maxInt(i64);
        var y = up(room.y);
        while (y <= room.y + room.height) : (y += step) {
            var x = up(room.x);
            while (x <= room.x + room.width) : (x += step) {
                const far = @as(i64, x) * x + @as(i64, y) * y;
                if (far >= nearest or !s.free(.{ .x = x, .y = y })) continue;
                nearest = far;
                found = .{ .x = x, .y = y };
            }
        }
        return found;
    }

    // the offsets that keep the copies in the area; null for none
    fn offsets(s: *const Search) ?Rect {
        const controls = s.session.controls.items;
        var left: i32 = std.math.maxInt(i32);
        var top: i32 = std.math.maxInt(i32);
        var right: i32 = std.math.minInt(i32);
        var bottom: i32 = std.math.minInt(i32);
        for (controls[s.had..], s.holders[s.had..]) |*c, holder| {
            if (holder != null or placed(c)) continue;
            const r = Session.rect(c);
            left = @min(left, r.x);
            top = @min(top, r.y);
            right = @max(right, r.x + r.width);
            bottom = @max(bottom, r.y + r.height);
        }
        const in = s.inside();
        const x = @min(in.x + s.gap - left, 0);
        const y = @min(in.y + s.gap - top, 0);
        const width = in.x + in.width - s.gap - right - x;
        const height = in.y + in.height - s.gap - bottom - y;
        if (width < 0 or height < 0) return null;
        return .{ .x = x, .y = y, .width = width, .height = height };
    }

    // where controls go in the area
    fn inside(s: *const Search) Rect {
        const form = &s.session.form;
        const controls = s.session.controls.items;
        var r: Rect = if (s.area) |i| Session.rect(&controls[i]) else .{ .x = 0, .y = 0, .width = form.width, .height = form.height };
        const above: i32 = if (s.area) |i| (if (controls[i].kind == .tabs) tabs_height else text_height) else 0;
        r.y += above;
        r.height -= above;
        if (s.area == null) for (controls) |*c| {
            if (c.kind.info().bottom) r.height = @min(r.height, c.y);
        };
        return r;
    }

    // whether the copies, moved by `by`, are clear of what they are to be clear of
    fn free(s: *const Search, by: Offset) bool {
        const controls = s.session.controls.items;
        for (controls[0..s.had], 0..) |*o, i| {
            if (o.kind.info().bottom or s.around(i) or !s.shownInArea(o)) continue;
            const there = Session.rect(o);
            const whole = s.of == .all or isContainer(o);
            const kept: Rect = .{ .x = there.x - s.gap, .y = there.y - s.gap, .width = there.width + 2 * s.gap, .height = there.height + 2 * s.gap };
            for (controls[s.had..], s.holders[s.had..]) |*c, holder| {
                if (holder != null or placed(c)) continue;
                var r = Session.rect(c);
                r.x += by.x;
                r.y += by.y;
                // a control whose corner is in a copy would be the copy's
                if (if (whole) overlap(r, kept) else r.contains(there.x, there.y)) return false;
            }
        }
        return true;
    }

    // whether the control at `index` is the area, or a container the area lies in
    fn around(s: *const Search, index: usize) bool {
        var at = s.area;
        while (at) |i| : (at = groups.container(s.session.controls.items, i)) if (i == index) return true;
        return false;
    }

    // whether `control` is on the page the area's controls are on
    fn shownInArea(s: *const Search, control: *const Control) bool {
        const area = s.area orelse return control.page == 0;
        const box = &s.session.controls.items[area];
        if (box.kind != .tabs) return groups.samePage(control, box);
        return control.page == pages.shownPage(s.session, area) and std.mem.eql(u8, control.tab, box.name);
    }
};

// the container that all the copies no other takes along lie in; null for the form
fn home(controls: []const Control, had: usize, holders: []const ?usize) ?usize {
    var found: ?usize = null;
    var first = true;
    for (controls[had..], holders[had..], had..) |*c, holder, i| {
        if (holder != null or placed(c)) continue;
        const in = groups.container(controls, i);
        if (!first and in != found) return null;
        found = in;
        first = false;
    }
    // another copy is no place for them
    return if (found) |i| (if (i < had) i else null) else null;
}

fn isContainer(control: *const Control) bool {
    return control.kind == .groupbox or control.kind == .tabs;
}

// whether docking or its kind says where the control is
fn placed(control: *const Control) bool {
    return control.dock != .none or control.kind.info().bottom;
}

fn overlap(a: Rect, b: Rect) bool {
    return a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height;
}

// the first multiple of the step that is not less than `value`
fn up(value: i32) i32 {
    return -@divFloor(-value, step) * step;
}
