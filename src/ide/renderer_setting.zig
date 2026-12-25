//! How the window draws, the user file's `renderer` (#494): `auto`, the
//! GPU through Vulkan where a device and the window's surface can be had
//! and the software rasterizer elsewhere; `vulkan`, the same but said in
//! the status bar when it falls back; `software`, the rasterizer always.

const std = @import("std");
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;

pub const Renderer = enum { auto, vulkan, software };

/// The setting of the user file's `text`; `auto` without one, or for a
/// value it does not know.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Renderer {
    return settings_text.readChoice(Renderer, gpa, text, "renderer", .auto);
}

/// `r` as config text; none for `auto`.
pub fn write(gpa: Allocator, r: Renderer) Allocator.Error![]u8 {
    return settings_text.writeChoice(gpa, "renderer", r, .auto);
}
