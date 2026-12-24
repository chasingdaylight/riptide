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

/// The setting `name` of the config text `text` as one of `T`'s tags;
/// `default` without one, or for a value it does not know.
pub fn readChoice(comptime T: type, gpa: Allocator, text: []const u8, name: []const u8, default: T) Allocator.Error!T {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    const v = try value(arena, parsed.root, name) orelse return default;
    return std.meta.stringToEnum(T, std.mem.trim(u8, v, " \t")) orelse default;
}

/// `choice` as the setting `name`; no text for `default`.
pub fn writeChoice(gpa: Allocator, name: []const u8, choice: anytype, default: @TypeOf(choice)) Allocator.Error![]u8 {
    if (choice == default) return gpa.dupe(u8, "");
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    return gpa.dupe(u8, try setting(arena_state.allocator(), name, @tagName(choice)));
}

/// The setting `name` of the config text `text`; `default` without one, or
/// for a value that is neither on nor off.
pub fn readFlag(gpa: Allocator, text: []const u8, name: []const u8, default: bool) Allocator.Error!bool {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    return flag(try value(arena, parsed.root, name) orelse return default) orelse default;
}

/// `on` as the setting `name`; no text for `default`.
pub fn writeFlag(gpa: Allocator, name: []const u8, on: bool, default: bool) Allocator.Error![]u8 {
    if (on == default) return gpa.dupe(u8, "");
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    return gpa.dupe(u8, try setting(arena_state.allocator(), name, if (on) "1" else "0"));
}

/// Whether a setting's value `v` is on: `1` or `true`; off: `0` or
/// `false`; null for anything else.
pub fn flag(v: []const u8) ?bool {
    const t = std.mem.trim(u8, v, " \t");
    if (std.mem.eql(u8, t, "1") or std.ascii.eqlIgnoreCase(t, "true")) return true;
    if (std.mem.eql(u8, t, "0") or std.ascii.eqlIgnoreCase(t, "false")) return false;
    return null;
}

/// The value of `root`'s child `name`, unescaped; null when it has none.
pub fn value(arena: Allocator, root: *const Node, name: []const u8) Allocator.Error!?[]const u8 {
    const n = root.childFromString(name) orelse return null;
    const v = n.first orelse return null;
    return try metadesk.escape.raw(arena, v.string);
}
