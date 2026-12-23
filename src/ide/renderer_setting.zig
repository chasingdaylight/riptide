//! How the window draws, the user file's `renderer` (#494): `auto`, the
//! GPU through Vulkan where a device and the window's surface can be had
//! and the software rasterizer elsewhere; `vulkan`, the same but said in
//! the status bar when it falls back; `software`, the rasterizer always.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;

pub const Renderer = enum { auto, vulkan, software };

/// The setting of the user file's `text`; `auto` without one, or for a
/// value it does not know.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Renderer {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    const v = try settings_text.value(arena, parsed.root, "renderer") orelse return .auto;
    return std.meta.stringToEnum(Renderer, std.mem.trim(u8, v, " \t")) orelse .auto;
}

/// `r` as config text; none for `auto`.
pub fn write(gpa: Allocator, r: Renderer) Allocator.Error![]u8 {
    if (r == .auto) return gpa.dupe(u8, "");
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    return gpa.dupe(u8, try settings_text.setting(arena_state.allocator(), "renderer", @tagName(r)));
}
