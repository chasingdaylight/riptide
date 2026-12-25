//! The stacks of implicit parameters the next boxes are built with, one
//! line per stack in `Stacks`: its name, type and value when nothing is
//! pushed. A value set with `setNext` is popped after the next box.
//!
//! After `UI_StackTable` (`src/ui/ui.mdesk`) and what it generates
//! (`src/ui/generated/ui.meta.h`, `ui.meta.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. Each stack
//! is rgl's (`rgl.drawlist.Stack`).

const std = @import("std");
const base = @import("base.zig");
const event = @import("event.zig");
const fnt = @import("rstd").rgl.font.cache;
const key = @import("key.zig");
const size = @import("size.zig");
const theme = @import("theme.zig");
const wm = @import("wm.zig");
const Box = @import("Box.zig");

const Allocator = std.mem.Allocator;
const RGBAf32 = base.RGBAf32;

/// One stack, its values in a list kept from frame to frame.
pub const Stack = @import("rstd").rgl.drawlist.Stack;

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
