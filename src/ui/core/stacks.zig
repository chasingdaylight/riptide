//! The stacks of implicit parameters the next boxes are built with, one
//! line per stack in `Stacks`: its name, type and value when nothing is
//! pushed. A value set with `setNext` is popped after the next box.
//!
//! After `UI_StackTable` (`src/ui/ui.mdesk`), what it generates
//! (`src/ui/generated/ui.meta.h`, `ui.meta.c`) and `UI_StackTopImpl`,
//! `UI_StackBottomImpl`, `UI_StackPushImpl`, `UI_StackPopImpl` and
//! `UI_StackSetNextImpl` (`src/ui/ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const event = @import("event.zig");
const fnt = @import("../font/__root__.zig");
const key = @import("key.zig");
const size = @import("size.zig");
const theme = @import("theme.zig");
const wm = @import("wm.zig");
const Box = @import("Box.zig");

const Allocator = std.mem.Allocator;
const RGBAf32 = base.RGBAf32;

/// One stack, its values in a list kept from frame to frame.
pub fn Stack(comptime T: type) type {
    return struct {
        const Self = @This();
        pub const Value = T;

        /// What `top` gives when nothing is pushed (the reference's nil node).
        default: T,
        items: std.ArrayList(T) = .empty,
        /// The value at the bottom of what was pushed this frame.
        bottom_val: T,
        /// Counts pushes and pops.
        gen: u64 = 0,
        /// The top was set with `setNext` and goes after the next box.
        auto_pop: bool = false,

        pub fn init(default: T) Self {
            return .{ .default = default, .bottom_val = default };
        }

        pub fn deinit(self: *Self, gpa: Allocator) void {
            self.items.deinit(gpa);
        }

        /// Empties the stack for a new frame (`UI_InitStacks`).
        pub fn reset(self: *Self) void {
            self.items.clearRetainingCapacity();
            self.bottom_val = self.default;
            self.auto_pop = false;
        }

        pub fn top(self: *const Self) T {
            const n = self.items.items.len;
            return if (n == 0) self.default else self.items.items[n - 1];
        }

        pub fn bottom(self: *const Self) T {
            return self.bottom_val;
        }

        /// Nothing is pushed (the reference's top is its nil node).
        pub fn isEmpty(self: *const Self) bool {
            return self.items.items.len == 0;
        }

        /// The values from the top down, then the default: the reference's
        /// walk from the top node to the nil node.
        pub fn at(self: *const Self, depth: usize) ?T {
            const n = self.items.items.len;
            if (depth < n) return self.items.items[n - 1 - depth];
            if (depth == n) return self.default;
            return null;
        }

        /// Pushes `v` and returns the value it hides.
        pub fn push(self: *Self, gpa: Allocator, v: T) Allocator.Error!T {
            const old = self.top();
            try self.items.append(gpa, v);
            if (self.items.items.len == 1) self.bottom_val = v;
            self.auto_pop = false;
            self.gen += 1;
            return old;
        }

        /// Pops and returns the top value; with nothing pushed, returns the
        /// default and changes nothing, as the reference does.
        pub fn pop(self: *Self) T {
            const v = self.items.pop() orelse return self.default;
            self.auto_pop = false;
            self.gen += 1;
            return v;
        }

        /// Pushes `v` for the next box only and returns the value it hides.
        pub fn setNext(self: *Self, gpa: Allocator, v: T) Allocator.Error!T {
            const old = self.top();
            try self.items.append(gpa, v);
            self.auto_pop = true;
            self.gen += 1;
            return old;
        }
    };
}

/// The stacks (`UI_StackTable`): one field per stack, its default the
/// value with nothing pushed.
pub const Stacks = struct {
    parent: Stack(?*Box) = .init(null),
    child_layout_axis: Stack(base.Axis2) = .init(.x),
    fixed_x: Stack(f32) = .init(0),
    fixed_y: Stack(f32) = .init(0),
    fixed_width: Stack(f32) = .init(0),
    fixed_height: Stack(f32) = .init(0),
    pref_width: Stack(size.Size) = .init(.px(250, 1)),
    pref_height: Stack(size.Size) = .init(.px(30, 1)),
    min_width: Stack(f32) = .init(0),
    min_height: Stack(f32) = .init(0),
    permission_flags: Stack(event.PermissionFlags) = .init(event.permission.all),
    flags: Stack(Box.Flags) = .init(0),
    omit_flags: Stack(Box.Flags) = .init(0),
    focus_hot: Stack(theme.FocusKind) = .init(.none),
    focus_active: Stack(theme.FocusKind) = .init(.none),
    fastpath_codepoint: Stack(?u21) = .init(null),
    group_key: Stack(key.Key) = .init(.zero),
    transparency: Stack(f32) = .init(0),
    tag: Stack([]const u8) = .init(""),
    background_color: Stack(RGBAf32) = .init(.blank),
    text_color: Stack(RGBAf32) = .init(.blank),
    border_color: Stack(RGBAf32) = .init(.blank),
    squish: Stack(f32) = .init(0),
    hover_cursor: Stack(wm.Cursor) = .init(.pointer),
    font: Stack(?fnt.Tag) = .init(null),
    font_size: Stack(f32) = .init(24),
    text_raster_flags: Stack(fnt.RasterFlags) = .init(.{ .hinted = true }),
    tab_size: Stack(f32) = .init(24 * 4),
    corner_radius_00: Stack(f32) = .init(0),
    corner_radius_01: Stack(f32) = .init(0),
    corner_radius_10: Stack(f32) = .init(0),
    corner_radius_11: Stack(f32) = .init(0),
    visual_margin_x: Stack(f32) = .init(0),
    visual_margin_y: Stack(f32) = .init(0),
    blur_size: Stack(f32) = .init(0),
    text_padding: Stack(f32) = .init(0),
    text_alignment: Stack(Box.TextAlign) = .init(.left),

    pub fn deinit(self: *Stacks, gpa: Allocator) void {
        inline for (@typeInfo(Stacks).@"struct".field_names) |name| @field(self, name).deinit(gpa);
    }

    /// `UI_InitStacks`
    pub fn reset(self: *Stacks) void {
        inline for (@typeInfo(Stacks).@"struct".field_names) |name| @field(self, name).reset();
    }
};

/// A stack's name, for `State.push` and the rest.
pub const Id = std.meta.FieldEnum(Stacks);

/// The type of a stack's values.
pub fn Value(comptime id: Id) type {
    return @FieldType(Stacks, @tagName(id)).Value;
}
