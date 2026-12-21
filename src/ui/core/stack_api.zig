//! The stack operations, by the stack's name (`state.push(.pref_width,
//! .px(100, 1))`), and the helpers over several stacks. The tag stack has
//! its own (`tags.zig`), as its push also makes a tags key.
//!
//! After the generated `ui_top_*`, `ui_bottom_*`, `ui_push_*`, `ui_pop_*`
//! and `ui_set_next_*` (`src/ui/generated/ui.meta.c`), `ui_push_rect`,
//! `ui_pop_rect`, `ui_set_next_rect`, `ui_push_pref_size`,
//! `ui_pop_pref_size`, `ui_set_next_pref_size`, `ui_push_corner_radius`,
//! `ui_pop_corner_radius`, `ui_top_px_height` and `ui_em`
//! (`src/ui/ui_core.c`, `ui_core.h`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const size = @import("size.zig");
const stacks = @import("stacks.zig");
const tags = @import("tags.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const Bounds = base.Bounds;
const Id = stacks.Id;
const Value = stacks.Value;

fn stackOf(self: *State, comptime id: Id) *@FieldType(stacks.Stacks, @tagName(id)) {
    return &@field(self.stacks, @tagName(id));
}

fn noTag(comptime id: Id) void {
    if (id == .tag) @compileError("the tag stack is pushed with pushTag, popped with popTag");
}

pub fn top(self: *const State, comptime id: Id) Value(id) {
    return @field(self.stacks, @tagName(id)).top();
}

pub fn bottom(self: *const State, comptime id: Id) Value(id) {
    return @field(self.stacks, @tagName(id)).bottom();
}

/// Pushes `v`; returns the value it hides.
pub fn push(self: *State, comptime id: Id, v: Value(id)) Allocator.Error!Value(id) {
    noTag(id);
    return stackOf(self, id).push(self.gpa, v);
}

/// Pops; returns the value popped, or the default when nothing is pushed.
pub fn pop(self: *State, comptime id: Id) Value(id) {
    noTag(id);
    return stackOf(self, id).pop();
}

/// `v` for the next box built only; returns the value it hides.
pub fn setNext(self: *State, comptime id: Id, v: Value(id)) Allocator.Error!Value(id) {
    noTag(id);
    return stackOf(self, id).setNext(self.gpa, v);
}

/// Pops what `setNext` pushed, after a box is built (`UI_AutoPopStacks`).
pub fn autoPopAll(self: *State) void {
    inline for (@typeInfo(stacks.Stacks).@"struct".field_names) |name| {
        const s = &@field(self.stacks, name);
        if (s.auto_pop) {
            if (comptime std.mem.eql(u8, name, "tag")) {
                _ = tags.popTag(self);
            } else {
                _ = s.pop();
            }
            s.auto_pop = false;
        }
    }
}

/// `ui_push_rect`
pub fn pushRect(self: *State, r: Bounds) Allocator.Error!Bounds {
    const d = r.size();
    var old: Bounds = .{};
    old.min.x = try self.push(.fixed_x, r.min.x);
    old.min.y = try self.push(.fixed_y, r.min.y);
    old.max.x = old.min.x + try self.push(.fixed_width, d.x);
    old.max.y = old.min.y + try self.push(.fixed_height, d.y);
    return old;
}

/// `ui_pop_rect`
pub fn popRect(self: *State) Bounds {
    var r: Bounds = .{};
    r.min.x = self.pop(.fixed_x);
    r.min.y = self.pop(.fixed_y);
    r.max.x = r.min.x + self.pop(.fixed_width);
    r.max.y = r.min.y + self.pop(.fixed_height);
    return r;
}

/// `ui_set_next_rect`
pub fn setNextRect(self: *State, r: Bounds) Allocator.Error!void {
    const d = r.size();
    _ = try self.setNext(.fixed_x, r.min.x);
    _ = try self.setNext(.fixed_y, r.min.y);
    _ = try self.setNext(.fixed_width, d.x);
    _ = try self.setNext(.fixed_height, d.y);
}

/// `ui_push_pref_size`
pub fn pushPrefSize(self: *State, axis: base.Axis2, v: size.Size) Allocator.Error!size.Size {
    return switch (axis) {
        .x => self.push(.pref_width, v),
        .y => self.push(.pref_height, v),
    };
}

/// `ui_pop_pref_size`
pub fn popPrefSize(self: *State, axis: base.Axis2) size.Size {
    return switch (axis) {
        .x => self.pop(.pref_width),
        .y => self.pop(.pref_height),
    };
}

/// `ui_set_next_pref_size`
pub fn setNextPrefSize(self: *State, axis: base.Axis2, v: size.Size) Allocator.Error!size.Size {
    return switch (axis) {
        .x => self.setNext(.pref_width, v),
        .y => self.setNext(.pref_height, v),
    };
}

/// All four corners (`ui_push_corner_radius`).
pub fn pushCornerRadius(self: *State, v: f32) Allocator.Error!void {
    _ = try self.push(.corner_radius_00, v);
    _ = try self.push(.corner_radius_01, v);
    _ = try self.push(.corner_radius_10, v);
    _ = try self.push(.corner_radius_11, v);
}

/// `ui_pop_corner_radius`
pub fn popCornerRadius(self: *State) void {
    _ = self.pop(.corner_radius_00);
    _ = self.pop(.corner_radius_01);
    _ = self.pop(.corner_radius_10);
    _ = self.pop(.corner_radius_11);
}

/// The nearest preferred height in pixels on the stack, or the font size
/// if none is (`ui_top_px_height`).
pub fn topPxHeight(self: *const State) f32 {
    const s = &self.stacks.pref_height;
    var depth: usize = 0;
    while (s.at(depth)) |v| : (depth += 1) {
        if (v.kind == .pixels) return v.value;
    }
    return self.top(.font_size);
}

/// `value` times the top font size, in pixels (`ui_em`).
pub fn em(self: *const State, value: f32, strictness: f32) size.Size {
    return .px(value * self.top(.font_size), strictness);
}
