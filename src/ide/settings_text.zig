//! Settings as config text: a top-level node named for the setting with
//! its value as its one child (`main_font: "C:/f.ttf"`), as the RAD
//! Debugger's user and project files keep them.

const std = @import("std");
const metadesk = @import("rstd").metadesk;

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

/// The setting `name` of `string` as config text.
pub fn setting(arena: Allocator, name: []const u8, string: []const u8) Allocator.Error![]u8 {
    const n = try Node.new(arena, null, name);
    _ = try Node.new(arena, n, string);
    return metadesk.text(arena, n);
}

/// The value of `root`'s child `name`, unescaped; null when it has none.
pub fn value(arena: Allocator, root: *const Node, name: []const u8) Allocator.Error!?[]const u8 {
    const n = root.childFromString(name) orelse return null;
    const v = n.first orelse return null;
    return try metadesk.escape.raw(arena, v.string);
}
